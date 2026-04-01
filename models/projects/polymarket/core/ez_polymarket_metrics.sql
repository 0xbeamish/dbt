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
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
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
metrics_without_sports as (
    SELECT
        date,
        sum(spot_volume) as spot_volume_without_sports,
        sum(open_interest) as open_interest_without_sports
    FROM {{ ref("fact_polymarket_metrics_without_sports") }}
    GROUP BY 1
),
metrics_by_category as (
    SELECT
        date,
        SUM(CASE WHEN category = 'Sports' THEN spot_volume ELSE 0 END) as spot_volume_sports,
        SUM(CASE WHEN category = 'Politics' THEN spot_volume ELSE 0 END) as spot_volume_politics,
        SUM(CASE WHEN category = 'Crypto' THEN spot_volume ELSE 0 END) as spot_volume_crypto
    FROM {{ ref("fact_polymarket_metrics_by_category") }}
    GROUP BY 1
),
oi_data as (
    SELECT
        day as date,
        open_interest as tvl
    FROM {{ ref("fact_polymarket_oi") }}
),
fees_revenue_data as (
    SELECT date, fees, revenue
    FROM {{ ref("fact_polymarket_fees_revenue") }}
),

date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2020-09-01' AND date < to_date(sysdate())
)


SELECT
    date_spine.date
    , 'polymarket' as artemis_id

    -- Standardized Metrics
    , metrics.dau as spot_dau
    , metrics.volume as spot_volume
    , metrics.txns as spot_txns
    , metrics.open_interest
    , oi_data.tvl

    -- Bespoke Metrics
    , metrics_without_sports.spot_volume_without_sports as spot_volume_without_sports
    , metrics_without_sports.open_interest_without_sports as open_interest_without_sports
    , metrics_by_category.spot_volume_sports
    , metrics_by_category.spot_volume_politics
    , metrics_by_category.spot_volume_crypto

    -- Fee Data
    , coalesce(fees_revenue_data.fees, 0) as fees

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
left join metrics using (date)
left join metrics_without_sports using (date)
left join metrics_by_category using (date)
left join oi_data using (date)
left join fees_revenue_data using (date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date, custom_healing_days=5) }}