{{
    config(
        materialized="incremental",
        snowflake_warehouse="KALSHI",
        database="kalshi",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH metrics as (
    SELECT 
        date,
        spot_volume,
        spot_txns,
        open_interest,
        active_markets
     FROM {{ ref("fact_kalshi_metrics") }}
), 
metrics_without_sports as (
    SELECT
        date,
        sum(spot_volume) as spot_volume_without_sports,
        sum(open_interest) as open_interest_without_sports
    FROM {{ ref("fact_kalshi_metrics_without_sports") }}
    GROUP BY 1
),
metrics_by_category as (
    SELECT
        date,
        SUM(CASE WHEN category = 'Sports' THEN spot_volume ELSE 0 END) as spot_volume_sports,
        SUM(CASE WHEN category = 'Politics' THEN spot_volume ELSE 0 END) as spot_volume_politics,
        SUM(CASE WHEN category = 'Crypto' THEN spot_volume ELSE 0 END) as spot_volume_crypto
    FROM {{ ref("fact_kalshi_metrics_by_category") }}
    GROUP BY 1
),
gross_fees as (
    SELECT date, fees
    FROM {{ ref("fact_kalshi_gross_fees") }}
),

date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2021-06-30' AND date < to_date(sysdate())
)


SELECT 
    date_spine.date
    , 'kalshi' as artemis_id

    -- Standardized Metrics
    , metrics.spot_volume as spot_volume
    , metrics.spot_txns as spot_txns
    , metrics.open_interest

    -- Bespoke Metrics
    , metrics_without_sports.spot_volume_without_sports as spot_volume_without_sports
    , metrics_without_sports.open_interest_without_sports as open_interest_without_sports
    , metrics.active_markets as active_markets
    , metrics_by_category.spot_volume_sports
    , metrics_by_category.spot_volume_politics
    , metrics_by_category.spot_volume_crypto

    -- Fees
    , coalesce(gross_fees.fees, 0) as fees

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
left join metrics using (date)
left join metrics_without_sports using (date)
left join metrics_by_category using (date)
left join gross_fees using (date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date, custom_healing_days=5) }}