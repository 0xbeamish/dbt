{{
    config(
        materialized="incremental",
        snowflake_warehouse="STELLAR",
        database="stellar",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["chain_ez_metrics", "ai_agent_enabled"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with  date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2015-09-30'
    AND date < to_date(sysdate())
), fundamental_data as (
    select
        *
    from {{ source('PROD_LANDING', 'ez_stellar_metrics') }}
    QUALIFY
        ROW_NUMBER() OVER (PARTITION BY DATE ORDER BY DATE DESC) = 1
)
, rwa_tvl as (
    select *
    from {{ ref('fact_stellar_rwa_tvl') }}
    QUALIFY ROW_NUMBER() OVER (PARTITION BY date ORDER BY rwa_tvl DESC) = 1
)
, stablecoin_tvl as (
    -- Sum mktcap in USD across all stablecoins
    select
        date,
        sum(total_circulating_usd) as stablecoin_mc
    from {{ ref ('fact_stellar_stablecoin_tvl') }}
    group by
        date
)
, issued_supply_metrics as (
    select
        date,
        max_supply as max_supply_native,
        total_supply as total_supply_native,
        issued_supply as issued_supply_native,
        circulating_supply_native as circulating_supply_native
    from {{ ref('fact_stellar_issued_supply_and_float_dbt') }}
)
, prices as ({{ get_coingecko_price_with_latest("stellar") }})
, market_metrics as (
    select *
    from ({{ get_coingecko_metrics("stellar") }})
    qualify row_number() over (partition by date order by date) = 1
)
select
    date_spine.date
    , 'stellar' as artemis_id
    , fundamental_data.chain

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , fundamental_data.dau as chain_dau
    , fundamental_data.dau as dau
    , fundamental_data.wau as chain_wau
    , fundamental_data.mau as chain_mau
    , fundamental_data.classic_txns + fundamental_data.soroban_txns as chain_txns
    , chain_txns as txns
    , fundamental_data.returning_users as returning_users
    , fundamental_data.new_users as new_users

    -- Fee Data
    , fundamental_data.daily_fees as fees_native
    , fundamental_data.daily_fees * market_metrics.price as fees

    -- Supply Data
    , issued_supply_metrics.max_supply_native
    , issued_supply_metrics.total_supply_native
    , issued_supply_metrics.issued_supply_native as outstanding_supply_native
    , issued_supply_metrics.circulating_supply_native

    -- Financial Statement Metrics
    , fundamental_data.daily_fees as revenue_native
    , fundamental_data.daily_fees * market_metrics.price as passive_revenue
    , fundamental_data.daily_fees * market_metrics.price as revenue

    -- Stablecoin Metrics
    , stablecoin_mc as stablecoin_total_supply
    , stablecoin_tvl.stablecoin_mc

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- -- Bespoke Metrics
    , rwa_tvl.rwa_tvl as tokenized_market_cap
    , fundamental_data.soroban_txns as soroban_txns
    , fundamental_data.assets_deployed as assets_deployed
    , fundamental_data.operations as operations
    , fundamental_data.active_contracts as active_contracts
    , fundamental_data.ledgers_closed as ledgers_closed

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data USING(date)
left join prices USING(date)
left join market_metrics USING(date)
left join rwa_tvl USING(date)
left join stablecoin_tvl USING(date)
left join issued_supply_metrics USING(date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
