{{
    config(
        materialized="incremental",
        snowflake_warehouse="DEBRIDGE",
        database="debridge",
        schema="core",
        alias="ez_metrics",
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

{% set backfill_date = var("backfill_date", None) %}

with bridge_volume_fees as (
    select
        date
        , bridge_volume
        , ecosystem_revenue
        , bridge_txns
        , bridge_txns as txns
        , bridge_dau
        , ecosystem_revenue as fees
    from {{ ref("fact_debridge_fundamental_metrics") }}
),

buybacks as (
    select
        date
        , daily_buyback_native
        , cumulative_buyback_native
    from {{ ref("fact_debridge_buybacks") }}
),

fees as (
    select
        date
        , total_fees as fees
    from {{ ref("fact_debridge_fees") }}
),

treasury as (
    select
        date
        , total_usd_filled as treasury_value
    from {{ ref("fact_debridge_treasury") }}
),

inflows_outflows as (
    select
        date
        , SUM(inflow) as inflow
        , SUM(outflow) as outflow
    from {{ ref("fact_debridge_fundamental_metrics_by_chain") }}
    group by 1
),

market_metrics as ({{ get_coingecko_metrics("debridge") }}),

date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'bridge_volume_fees',
            'buybacks',
            'fees',
            'treasury',
            'inflows_outflows',
            'market_metrics'
        ]
    ) }}
)

select
    date_spine.date as date
    , 'debridge' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_turnover_circulating

    -- Usage Data
    , bridge_volume_fees.bridge_dau as bridge_dau
    , bridge_volume_fees.bridge_dau as dau
    , bridge_volume_fees.bridge_txns as bridge_txns
    , bridge_volume_fees.bridge_txns as txns
    , bridge_volume_fees.bridge_volume

    -- Fee Data
    , bridge_volume_fees.fees as bridge_fees
    , fees.fees as fees

    -- Economic Data
    , inflows_outflows.inflow
    , inflows_outflows.outflow

    -- Financial Statements
    , buybacks.daily_buyback_native as buybacks_native
    , treasury.treasury_value as treasury_value

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_fdv as token_turnover_fdv
    , market_metrics.token_volume as token_volume

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join bridge_volume_fees using (date)
left join market_metrics using (date)
left join buybacks using (date)
left join fees using (date)
left join treasury using (date)
left join inflows_outflows using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
