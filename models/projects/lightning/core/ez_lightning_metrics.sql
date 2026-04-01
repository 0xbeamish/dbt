{{
    config(
        materialized='incremental',
        snowflake_warehouse='BTC_TVL_WH',
        database='LIGHTNING',
        schema='core',
        alias='ez_metrics',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with tvl_data as (
    select
        date,
        tvl,
        tvl - LAG(tvl) OVER (ORDER BY date) AS tvl_net_change
    from {{ ref('fact_lightning_tvl') }}
)
, date_spine AS (
    SELECT
        date
    FROM {{ ref('dim_date_spine') }}
    where date between (select min(date) from tvl_data) and to_date(sysdate())
)

SELECT
    date_spine.date
    , 'lightning-network' as artemis_id
    -- Usage Metrics
    , tvl_data.tvl
    , tvl_data.tvl_net_change
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN tvl_data using (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
