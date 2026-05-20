{{
    config(
        materialized="incremental",
        snowflake_warehouse="FLUID",
        database='RESULTS',
        schema='EZ_METRICS',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

/*
    Fluid Protocol — Aggregated Daily Metrics

    Rolls up all Fluid revenue streams into a single protocol-level daily table.
    Fluid has 5 distinct fee/revenue sources:

    1. Lending interest (fact_fluid_lending_metrics_by_token)
       - fees: total borrower interest paid (rate-based daily estimate)
       - revenue: protocol's cut via on-chain revenue_accumulator delta

    2. DEX spot swaps (fact_fluid_dex_swaps)
       - fees: total trading fees paid by swappers (amountIn * fee / 1M)
       - revenue: protocol's treasury share (fees * revenueCut / 100)
       - remainder goes to LPs

    3. Lite Vault / iETHv2 (fact_fluid_lite_vault_revenue)
       - stETH yield vault with 20% performance fee + 0.05% exit fee
       - 100% goes to treasury (fees = revenue)

    4. DEX Lite (fact_fluid_dex_lite_revenue)
       - Gas-optimized stablecoin DEX, 100% of swap fees to treasury
       - fees = revenue

    5. Vault T1 / magnifier (fact_fluid_vault_revenue)
       - Rate spread between vault layer and liquidity layer
       - 100% goes to treasury (fees = revenue), negligible in practice

    Standardized columns:
      lending_interest_fees = lending borrower interest (stream 1)
      spot_fees    = DEX swap fees + DEX Lite fees (streams 2 + 4)
      vault_fees   = Lite Vault + Vault T1 revenue (streams 3 + 5)
      fees         = lending_interest_fees + spot_fees + vault_fees
      revenue      = protocol treasury share only
      earnings     = revenue - token_incentives

    Chains: Ethereum, Arbitrum, Base, Polygon, Plasma (varies by stream)
    Grain: one row per day (protocol-level aggregate across all chains)
*/

{% set backfill_date = var("backfill_date", None) %}

with
    lending_metrics as (
        select
            date
            , sum(total_borrow) as total_borrow
            , sum(total_supply) as total_supply
            , sum(interest_fees) as interest_fees
            , sum(lending_protocol_revenue) as lending_protocol_revenue
        from {{ ref("fact_fluid_lending_metrics_by_token") }}
        group by 1
    )
    , spot_metrics as (
        select
            date
            , sum(spot_txns) as spot_txns
            , sum(spot_dau) as spot_dau
            , sum(spot_volume) as spot_volume
        from {{ ref("fact_fluid_spot_metrics") }}
        group by 1
    )
    , dex_fees as (
        select
            date
            , sum(trading_fees) as spot_fees
            , sum(protocol_revenue) as protocol_revenue
            , sum(lp_fee) as lp_fee_allocation
        from {{ ref("fact_fluid_dex_swaps") }}
        group by 1
    )
    , market_metrics as (
        {{ get_coingecko_metrics('instadapp')}}
    )
    , token_incentives as (
        select
            date,
            sum(amount_usd) as token_incentives
        from {{ ref("fact_fluid_token_incentives") }}
        group by 1
    )
    , lite_vault_revenue as (
        select
            date
            , sum(lite_vault_revenue_usd) as lite_vault_protocol_revenue
        from {{ ref("fact_fluid_lite_vault_revenue") }}
        group by 1
    )
    , dex_lite_revenue as (
        select
            date
            , sum(dex_lite_revenue_usd) as dex_lite_protocol_revenue
        from {{ ref("fact_fluid_dex_lite_revenue") }}
        group by 1
    )
    , vault_revenue as (
        select
            date
            , sum(vault_revenue_usd) as vault_protocol_revenue
        from {{ ref("fact_fluid_vault_revenue") }}
        group by 1
    )
    , fluid_buybacks as (
        select
            date
            , amount_native as buybacks_native
            , amount as buybacks
        from {{ ref("fact_fluid_buybacks") }}
    )
    , treasury_data as (
        select
            date
            , sum(balance) as treasury
            , sum(case when lower(CONTRACT_ADDRESS) = lower('0x6f40d4a6237c257fff2db00fa0510deeecd303eb') then balance
                end) as own_token_treasury
            , sum(case when lower(CONTRACT_ADDRESS) = lower('0x6f40d4a6237c257fff2db00fa0510deeecd303eb') then balance_native
                end) as own_token_treasury_native
            , sum(case when lower(CONTRACT_ADDRESS) <> lower('0x6f40d4a6237c257fff2db00fa0510deeecd303eb') then balance
                end) as net_treasury
        from {{ ref('fact_fluid_treasury_balances') }}
        group by 1
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=['lending_metrics', 'market_metrics', 'fluid_buybacks', 'treasury_data', 'dex_fees', 'lite_vault_revenue', 'dex_lite_revenue', 'vault_revenue']) }}
    )

select
    ds.date

    -- Standardized Metrics

    -- Market Metrics
    , mm.price
    , mm.market_cap
    , mm.token_volume
    , mm.fdmc

    -- Lending Metrics
    , lm.total_borrow as lending_loans
    , lm.total_supply as lending_loan_capacity
    , coalesce(lm.total_supply, 0) - coalesce(lm.total_borrow, 0) as lending_borrowing_capacity
    , lm.total_supply as lending_deposits
    , lm.total_supply - lm.total_borrow as tvl

    -- Spot Metrics
    , sm.spot_txns as spot_txns
    , sm.spot_txns as txns
    , sm.spot_dau as spot_dau
    , sm.spot_dau as dau
    , sm.spot_volume as spot_volume

    -- Fee Metrics
    , case when date <= '2024-02-22' then 0 else lm.interest_fees end as lending_interest_fees -- There is a dq issue on 2024-02-20 to 2024-02-22, no data prior to 2024-02-20
    , coalesce(df.spot_fees, 0) + coalesce(dlr.dex_lite_protocol_revenue, 0) as spot_fees
    , coalesce(lv.lite_vault_protocol_revenue, 0) + coalesce(vr.vault_protocol_revenue, 0) as vault_fees
    , coalesce(lending_interest_fees, 0) + coalesce(df.spot_fees, 0)
        + coalesce(lv.lite_vault_protocol_revenue, 0)
        + coalesce(dlr.dex_lite_protocol_revenue, 0)
        + coalesce(vr.vault_protocol_revenue, 0) as fees

    -- Fee Allocation
    , df.lp_fee_allocation as lp_fee_allocation
    , df.protocol_revenue as treasury_fee_allocation

    -- Financial Statement
    , coalesce(lm.lending_protocol_revenue, 0) + coalesce(df.protocol_revenue, 0)
        + coalesce(lv.lite_vault_protocol_revenue, 0) + coalesce(dlr.dex_lite_protocol_revenue, 0)
        + coalesce(vr.vault_protocol_revenue, 0) as revenue
    , ti.token_incentives as token_incentives
    , coalesce(lm.lending_protocol_revenue, 0) + coalesce(df.protocol_revenue, 0)
        + coalesce(lv.lite_vault_protocol_revenue, 0) + coalesce(dlr.dex_lite_protocol_revenue, 0)
        + coalesce(vr.vault_protocol_revenue, 0)
        - coalesce(ti.token_incentives, 0) as earnings

    -- Buybacks
    , fb.buybacks_native as buybacks_native
    , fb.buybacks as buybacks

    -- Treasury
    , treasury_data.treasury
    , treasury_data.own_token_treasury
    , treasury_data.own_token_treasury_native
    , treasury_data.net_treasury

    -- Other Metrics
    , mm.token_turnover_circulating
    , mm.token_turnover_fdv


    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join lending_metrics lm using(date)
left join market_metrics mm using(date)
left join spot_metrics sm using(date)
left join dex_fees df using(date)
left join token_incentives ti using(date)
left join fluid_buybacks fb using(date)
left join lite_vault_revenue lv using(date)
left join dex_lite_revenue dlr using(date)
left join vault_revenue vr using(date)
left join treasury_data using(date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())
