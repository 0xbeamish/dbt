{{
    config(
        materialized="table",
        snowflake_warehouse="FLUID",
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        tags=["ai_agent_enabled", "production"]
    )
}}

/*
    Fluid Protocol — Daily Metrics by Chain

    Chain-level breakdown of ez_fluid_metrics. Same 5 revenue streams,
    but grouped by chain so you can see Ethereum vs Arbitrum vs Base etc.

    Grain: one row per (date, chain)

    Chain-specific notes:
      - token_incentives: Ethereum only (FLUID token claim events)
      - buybacks: Ethereum only (treasury buybacks)
      - lite_vault: Ethereum only (iETHv2 is Ethereum-only)
      - dex_lite: Ethereum only
      - vault_t1: Ethereum + Arbitrum (Base configured but no data yet)
      - lending + DEX swaps: all 5 chains

    Materialized as table (not incremental) — full rebuild each run since
    the chain dimension makes incremental merge complex for little benefit.

    Standardized columns:
      spot_fees  = DEX swap fees + DEX Lite fees
      vault_fees = Lite Vault + Vault T1 revenue

    See ez_fluid_metrics.sql for detailed documentation of each revenue stream.
*/

with
    lending_metrics as (
        select
            date
            , chain
            , sum(total_borrow) as total_borrow
            , sum(total_supply) as total_supply
            , sum(interest_fees) as interest_fees
            , sum(lending_protocol_revenue) as lending_protocol_revenue
        from {{ ref("fact_fluid_lending_metrics_by_token") }}
        group by 1,2
    )
    , spot_metrics as (
        select
            date
            , chain
            , sum(spot_txns) as spot_txns
            , sum(spot_dau) as spot_dau
            , sum(spot_volume) as spot_volume
        from {{ ref("fact_fluid_spot_metrics") }}
        group by 1,2
    )
    , dex_fees as (
        select
            date
            , chain
            , sum(trading_fees) as spot_fees
            , sum(protocol_revenue) as protocol_revenue
            , sum(lp_fee) as lp_fee_allocation
        from {{ ref("fact_fluid_dex_swaps") }}
        group by 1, 2
    )
    , lite_vault_revenue as (
        select
            date
            , chain
            , sum(lite_vault_revenue_usd) as lite_vault_protocol_revenue
        from {{ ref("fact_fluid_lite_vault_revenue") }}
        group by 1, 2
    )
    , dex_lite_revenue as (
        select
            date
            , chain
            , sum(dex_lite_revenue_usd) as dex_lite_protocol_revenue
        from {{ ref("fact_fluid_dex_lite_revenue") }}
        group by 1, 2
    )
    , vault_revenue as (
        select
            date
            , chain
            , sum(vault_revenue_usd) as vault_protocol_revenue
        from {{ ref("fact_fluid_vault_revenue") }}
        group by 1, 2
    )
    , token_incentives as (
        select
            date
            , 'ethereum' as chain
            , sum(amount_usd) as token_incentives
        from {{ ref("fact_fluid_token_incentives") }}
        group by 1, 2
    )
    , fluid_buybacks as (
        select
            date
            , 'ethereum' as chain
            , amount_native
            , amount
        from {{ ref("fact_fluid_buybacks") }}
    )
    , date_chain_spine as (
        {{ custom_date_spine(ctes_list=['lending_metrics', 'spot_metrics', 'dex_fees', 'fluid_buybacks', 'lite_vault_revenue', 'dex_lite_revenue', 'vault_revenue', 'token_incentives'], column_name='chain') }}
    )
    
select 
    dcs.date
    , 'fluid' as artemis_id
    , dcs.chain

    -- Standardized Metrics

    -- Lending Metrics
    , lm.total_borrow as lending_loans
    , lm.total_supply as lending_loan_capacity
    , coalesce(lm.total_supply, 0) - coalesce(lm.total_borrow, 0) as lending_borrowing_capacity
    , lm.total_supply as lending_deposits
    , lm.total_supply - lm.total_borrow as tvl

    -- Spot Metrics
    , sm.spot_txns as spot_txns
    , sm.spot_dau as spot_dau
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
    , ti.token_incentives
    , coalesce(lm.lending_protocol_revenue, 0) + coalesce(df.protocol_revenue, 0)
        + coalesce(lv.lite_vault_protocol_revenue, 0) + coalesce(dlr.dex_lite_protocol_revenue, 0)
        + coalesce(vr.vault_protocol_revenue, 0)
        - coalesce(ti.token_incentives, 0) as earnings

    -- Buybacks
    , fb.amount_native as buybacks_native
    , fb.amount as buybacks

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_chain_spine dcs
left join lending_metrics lm using (date, chain)
left join spot_metrics sm using (date, chain)
left join dex_fees df using (date, chain)
left join lite_vault_revenue lv using (date, chain)
left join dex_lite_revenue dlr using (date, chain)
left join vault_revenue vr using (date, chain)
left join token_incentives ti using (date, chain)
left join fluid_buybacks fb using (date, chain)
where {{ filter_null_metrics(['lm', 'sm', 'df', 'fb', 'lv', 'dlr', 'vr', 'ti']) }}
and dcs.date < to_date(sysdate())
