{{
    config(
        materialized='incremental',
        snowflake_warehouse='AETHIR',
        database='RESULTS',
        schema='EZ_METRICS',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with aethir_supply_data as (
    SELECT
        date,
        total_supply_native,
        outstanding_supply_native,
        circulating_supply_native,
        revenue
    FROM {{ ref('fact_aethir_supply_data') }}
)

, market_metrics as (
    {{ get_coingecko_metrics('aethir') }}
)

, date_spine AS (
  SELECT date
  FROM {{ ref('dim_date_spine') }}
  WHERE date BETWEEN DATE '2024-06-11' AND TO_DATE(SYSDATE())
)

select
    date_spine.date
    , 'aethir' as artemis_id

    -- Standardized Metrics

    -- Market Metrics
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Financial Data
    , aethir_supply_data.revenue AS active_revenue
    , 0 as passive_revenue
    , aethir_supply_data.revenue AS revenue

    -- Supply Data
    , aethir_supply_data.total_supply_native
    , aethir_supply_data.outstanding_supply_native
    , aethir_supply_data.circulating_supply_native

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join aethir_supply_data using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
