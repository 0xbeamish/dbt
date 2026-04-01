{{
    config(
        materialized="incremental",
        snowflake_warehouse="X402",
        database="X402",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key=["date"],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date_spine.date
        FROM {{ ref('dim_date_spine') }} date_spine
        WHERE date_spine.date >= '2025-05-01'
            AND date_spine.date < TO_DATE(SYSDATE())
    )
    , aggregated AS (
        SELECT
            date
            , SUM(txns) as txns
            , SUM(volume) as volume
            , SUM(real_txns) AS real_txns
            , SUM(gamed_txns) AS gamed_txns
            , SUM(real_volume) AS real_volume
            , SUM(gamed_volume) AS gamed_volume
        FROM {{ ref('fact_x402_agg_txns') }}
        GROUP BY 1
    )
    , qualified_sellers AS (
        -- Base CTE for sellers meeting qualification criteria:
        --   1. More than 2 real (non-gamed) transactions on that day
        --   2. At least 2 unique buyers (each with at least one real txn)
        SELECT
            date
            , ARRAY_TO_STRING(seller_address, ',') AS seller_key
        FROM {{ ref('fact_x402_all_txns') }}
        WHERE facilitator_name != 'other'  -- Exclude unlabeled facilitators
            AND fraud_flag = 0  -- Only count real (non-gamed) transactions
        GROUP BY 1, 2
        HAVING COUNT(*) > 2  -- More than 2 real transactions
            AND COUNT(DISTINCT buyer_address) >= 2  -- At least 2 unique buyers
    )
    , active_sellers AS (
        -- Count unique sellers active on each day
        SELECT
            date
            , COUNT(DISTINCT seller_key) AS active_sellers
        FROM qualified_sellers
        GROUP BY 1
    )
    , cumulative_sellers AS (
        -- Running total of unique sellers over time (one row per date)
        SELECT
            date
            , SUM(new_sellers) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_sellers
        FROM (
            SELECT
                date
                , COUNT(*) AS new_sellers
            FROM (
                SELECT
                    date
                    , seller_key
                    , ROW_NUMBER() OVER (PARTITION BY seller_key ORDER BY date) AS rn
                FROM qualified_sellers
            )
            WHERE rn = 1  -- First appearance of each seller
            GROUP BY date  -- Aggregate to one row per date
        )
    )
    , buyer_rows AS (
        -- Single scan of fact_x402_all_txns for buyer data (real txns only)
        SELECT date, buyer_address
        FROM {{ ref('fact_x402_all_txns') }}
        WHERE fraud_flag = 0
    )
    , active_buyers AS (
        SELECT date, COUNT(DISTINCT buyer_address) AS active_buyers
        FROM buyer_rows
        GROUP BY 1
    )
    , cumulative_buyers AS (
        SELECT
            date
            , SUM(new_buyers) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_buyers
        FROM (
            SELECT date, COUNT(*) AS new_buyers
            FROM (
                SELECT date, buyer_address
                    , ROW_NUMBER() OVER (PARTITION BY buyer_address ORDER BY date) AS rn
                FROM buyer_rows
            )
            WHERE rn = 1
            GROUP BY date
        )
    )

SELECT
    date_spine.date
    , COALESCE(aggregated.txns, 0) AS txns
    , COALESCE(aggregated.volume, 0) AS volume
    , CASE WHEN COALESCE(aggregated.txns, 0) > 0 THEN COALESCE(aggregated.volume, 0) / aggregated.txns ELSE 0 END AS avg_txn_size
    , COALESCE(aggregated.real_txns, 0) AS real_txns
    , COALESCE(aggregated.gamed_txns, 0) AS gamed_txns
    , COALESCE(aggregated.real_volume, 0) AS real_volume
    , COALESCE(aggregated.gamed_volume, 0) AS gamed_volume
    , CASE WHEN COALESCE(aggregated.txns, 0) > 0 THEN COALESCE(aggregated.gamed_txns, 0)::FLOAT / aggregated.txns::FLOAT ELSE 0 END AS percent_gamed_txns
    , CASE WHEN COALESCE(aggregated.volume, 0) > 0 THEN COALESCE(aggregated.gamed_volume, 0)::FLOAT / aggregated.volume::FLOAT ELSE 0 END AS percent_gamed_volume
    , COALESCE(active_sellers.active_sellers, 0) AS sellers  -- Unique sellers active on a given day (>2 real txns, >=2 unique buyers)
    , COALESCE(cumulative_sellers.cumulative_sellers, LAG(cumulative_sellers.cumulative_sellers) IGNORE NULLS OVER (ORDER BY date_spine.date), 0) AS cumulative_sellers
    , COALESCE(active_buyers.active_buyers, 0) AS buyers  -- Unique buyers active on a given day (real txns only)
    , COALESCE(cumulative_buyers.cumulative_buyers, LAG(cumulative_buyers.cumulative_buyers) IGNORE NULLS OVER (ORDER BY date_spine.date), 0) AS cumulative_buyers

    -- timestamp columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN aggregated
    ON date_spine.date = aggregated.date
LEFT JOIN active_sellers
    ON date_spine.date = active_sellers.date
LEFT JOIN cumulative_sellers
    ON date_spine.date = cumulative_sellers.date
LEFT JOIN active_buyers
    ON date_spine.date = active_buyers.date
LEFT JOIN cumulative_buyers
    ON date_spine.date = cumulative_buyers.date
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())
