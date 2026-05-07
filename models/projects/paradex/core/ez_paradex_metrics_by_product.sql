{{
    config(
        materialized='table',
        snowflake_warehouse='PARADEX',
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH volume AS (
    SELECT
        "date" AS date,
        'Futures' AS product_type,
        "perp_volume" AS volume
    FROM {{ source('PROD_LANDING', 'raw_paradex_daily_volumes') }}
    UNION ALL
    SELECT
        "date" AS date,
        'Options' AS product_type,
        COALESCE(
            TRY_TO_DOUBLE(OBJECT_CONSTRUCT_KEEP_NULL(*)['perp_option_volume']::string),
            TRY_TO_DOUBLE(OBJECT_CONSTRUCT_KEEP_NULL(*)['options_volume']::string)
        ) AS volume
    FROM {{ source('PROD_LANDING', 'raw_paradex_daily_volumes') }}
),
oi AS (
    SELECT
        "date" AS date,
        CASE "type"
            WHEN 'Perp Future' THEN 'Futures'
            WHEN 'Perp Option' THEN 'Options'
        END AS product_type,
        "open_interest" AS open_interest
    FROM {{ source('PROD_LANDING', 'raw_paradex_open_interest') }}
),
fees AS (
    SELECT
        "date" AS date,
        CASE LOWER(src_type)
            WHEN 'perp_fees'   THEN 'Futures'
            WHEN 'option_fees' THEN 'Options'
        END AS product_type,
        fees
    FROM {{ source('PROD_LANDING', 'raw_paradex_fees') }}
    UNPIVOT (
        fees FOR src_type IN ("perp_fees", "option_fees")
    )
),
date_spine AS (
    {{ custom_date_spine(
        ctes_list=['volume'],
        column_name='product_type'
    ) }}
)
SELECT
    ds.date,
    ds.product_type as product,
    COALESCE(SUM(v.volume), 0)         AS perp_volume,
    COALESCE(SUM(o.open_interest), 0)  AS open_interest,
    COALESCE(SUM(f.fees), 0)           AS perp_fees
FROM date_spine ds
LEFT JOIN volume v
    ON v.date = ds.date
   AND v.product_type = ds.product_type
LEFT JOIN oi o
    ON o.date = ds.date
   AND o.product_type = ds.product_type
LEFT JOIN fees f
    ON f.date = ds.date
   AND f.product_type = ds.product_type
GROUP BY 1, 2
ORDER BY 1, 2
