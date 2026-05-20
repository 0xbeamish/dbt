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
        active_markets,
        open_interest,
        pct_of_polygon_txns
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
us_by_category as (
    SELECT
        date,
        SUM(CASE WHEN category = 'Sports' THEN spot_volume ELSE 0 END) as us_spot_volume_sports,
        SUM(CASE WHEN category = 'Politics' THEN spot_volume ELSE 0 END) as us_spot_volume_politics
    FROM {{ ref("fact_polymarket_us_metrics_by_category") }}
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
us_data as (
    SELECT date, volume as us_volume, txns as us_txns, fees as us_fees, open_interest as us_open_interest
    FROM {{ ref("fact_polymarket_us_metrics") }}
),
uma_disputes_data as (
    SELECT date, uma_disputes_count, uma_unique_disputers
    FROM {{ ref("fact_polymarket_uma_disputes") }}
),
maker_rebates_data as (
    SELECT date, maker_rebates, maker_rebate_makers
    FROM {{ ref("fact_polymarket_maker_rebates") }}
),

date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2020-09-01' AND date < to_date(sysdate())
)


SELECT
    date_spine.date
    , 'polymarket' as artemis_id

    -- Standardized Metrics (global + US combined)
    , metrics.dau as spot_dau
    , coalesce(metrics.volume, 0) + coalesce(us_data.us_volume, 0) as spot_volume
    , coalesce(metrics.txns, 0) + coalesce(us_data.us_txns, 0) as spot_txns
    , coalesce(metrics.open_interest, 0) + coalesce(us_data.us_open_interest, 0) as open_interest
    , oi_data.tvl
    , metrics.active_markets
    , metrics.pct_of_polygon_txns

    -- Bespoke Metrics
    , metrics_without_sports.spot_volume_without_sports as spot_volume_without_sports
    , metrics_without_sports.open_interest_without_sports as open_interest_without_sports
    , coalesce(metrics_by_category.spot_volume_sports, 0) + coalesce(us_by_category.us_spot_volume_sports, 0) as spot_volume_sports
    , coalesce(metrics_by_category.spot_volume_politics, 0) + coalesce(us_by_category.us_spot_volume_politics, 0) as spot_volume_politics
    , metrics_by_category.spot_volume_crypto

    -- UMA Dispute Metrics
    , uma_disputes_data.uma_disputes_count
    , uma_disputes_data.uma_unique_disputers

    -- Maker Rebate Metrics
    , coalesce(maker_rebates_data.maker_rebates, 0) as maker_rebates
    , coalesce(maker_rebates_data.maker_rebate_makers, 0) as maker_rebate_makers

    -- Fee Data (global on-chain + US exchange)
    , coalesce(fees_revenue_data.fees, 0) + coalesce(us_data.us_fees, 0) as fees

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
left join metrics using (date)
left join metrics_without_sports using (date)
left join metrics_by_category using (date)
left join oi_data using (date)
left join fees_revenue_data using (date)
left join us_data using (date)
left join us_by_category using (date)
left join uma_disputes_data using (date)
left join maker_rebates_data using (date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date, custom_healing_days=5) }}
