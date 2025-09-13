{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        database="polymarket",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        tags=["ez_metrics"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH metrics as (
    SELECT 
        date,
        dau,
        volume,
        txns,
        open_interest
     FROM {{ ref("fact_polymarket_metrics") }}
), 

date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2022-11-21' AND date < to_date(sysdate())
)


SELECT 
    date_spine.date
    , 'polymarket' as artemis_id

    -- Standardized Metrics
    , metrics.dau as spot_dau
    , metrics.volume as spot_volume
    , metrics.txns as spot_txns
    , metrics.open_interest

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
left join metrics using (date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date, custom_healing_days=5) }}