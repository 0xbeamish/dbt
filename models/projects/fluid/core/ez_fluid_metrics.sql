{{
    config(
        materialized="incremental",
        snowflake_warehouse="FLUID",
        database="fluid",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics", "ai_agent_enabled"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    lending_metrics as (
        select
            date
            , sum(total_borrow) as total_borrow
            , sum(total_supply) as total_supply
            , sum(interest_fees) as interest_fees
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
        {{ custom_date_spine(ctes_list=['lending_metrics', 'market_metrics', 'fluid_buybacks', 'treasury_data']) }}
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
    , lm.total_supply as lending_deposits
    , lm.total_supply - lm.total_borrow as tvl

    -- Spot Metrics
    , sm.spot_txns as spot_txns
    , sm.spot_txns as txns
    , sm.spot_dau as spot_dau
    , sm.spot_dau as dau
    , sm.spot_volume as spot_volume

    -- Fee Metrics
    , lm.interest_fees as lending_interest_fees
    , lm.interest_fees as fees
    -- TODO Add spot_fees and fees metric
    , ti.token_incentives as token_incentives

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
left join token_incentives ti using(date)
left join fluid_buybacks fb using(date)
left join treasury_data using(date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())
