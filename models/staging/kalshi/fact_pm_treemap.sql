{{
    config(
        materialized="incremental",
        snowflake_warehouse="KALSHI",
        unique_key=["date", "platform", "category", "event_id", "ranked_by"],
        incremental_strategy="merge"
    )
}}

WITH kalshi AS (
    SELECT
        date,
        'kalshi' AS platform,
        category,
        event_id,
        event_title,
        spot_volume,
        open_interest
    FROM {{ ref("fact_kalshi_metrics_by_market") }}
    {% if is_incremental() %}
    WHERE date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),

poly_vol AS (
    SELECT
        date,
        category,
        event_id,
        event_title,
        SUM(spot_volume) AS spot_volume
    FROM {{ ref("fact_polymarket_volume_by_market") }}
    {% if is_incremental() %}
    WHERE date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
    GROUP BY 1, 2, 3, 4
),

poly_oi AS (
    SELECT
        date,
        category,
        event_id,
        event_title,
        SUM(open_interest) AS open_interest
    FROM {{ ref("fact_polymarket_oi_by_market") }}
    {% if is_incremental() %}
    WHERE date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
    GROUP BY 1, 2, 3, 4
),

poly_combined AS (
    SELECT
        COALESCE(v.date, o.date) AS date,
        'polymarket' AS platform,
        COALESCE(v.category, o.category) AS category,
        COALESCE(v.event_id, o.event_id) AS event_id,
        COALESCE(v.event_title, o.event_title) AS event_title,
        COALESCE(v.spot_volume, 0) AS spot_volume,
        COALESCE(o.open_interest, 0) AS open_interest
    FROM poly_vol v
    FULL OUTER JOIN poly_oi o
        ON v.date = o.date AND v.event_id = o.event_id
),

all_markets AS (
    SELECT * FROM kalshi
    UNION ALL
    SELECT * FROM poly_combined
),

ranked_vol AS (
    SELECT *,
        ROW_NUMBER() OVER (
            PARTITION BY date, platform, category
            ORDER BY spot_volume DESC
        ) AS rn
    FROM all_markets
),

ranked_oi AS (
    SELECT *,
        ROW_NUMBER() OVER (
            PARTITION BY date, platform, category
            ORDER BY open_interest DESC
        ) AS rn
    FROM all_markets
),

top_vol AS (
    SELECT date, platform, category, event_id, event_title,
           spot_volume, open_interest, rn AS rank
    FROM ranked_vol
    WHERE rn <= 20
),

other_vol AS (
    SELECT date, platform, category,
           '__other__' AS event_id,
           COUNT(*)::VARCHAR AS event_title,
           SUM(spot_volume) AS spot_volume,
           SUM(open_interest) AS open_interest,
           0 AS rank
    FROM ranked_vol
    WHERE rn > 20
    GROUP BY 1, 2, 3
),

top_oi AS (
    SELECT date, platform, category, event_id, event_title,
           spot_volume, open_interest, rn AS rank
    FROM ranked_oi
    WHERE rn <= 20
),

other_oi AS (
    SELECT date, platform, category,
           '__other__' AS event_id,
           COUNT(*)::VARCHAR AS event_title,
           SUM(spot_volume) AS spot_volume,
           SUM(open_interest) AS open_interest,
           0 AS rank
    FROM ranked_oi
    WHERE rn > 20
    GROUP BY 1, 2, 3
)

SELECT *, 'volume' AS ranked_by FROM top_vol
UNION ALL
SELECT *, 'volume' AS ranked_by FROM other_vol
UNION ALL
SELECT *, 'oi' AS ranked_by FROM top_oi
UNION ALL
SELECT *, 'oi' AS ranked_by FROM other_oi
