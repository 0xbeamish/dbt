{{ config(materialized="table", snowflake_warehouse="KALSHI") }}

WITH cat AS (
    SELECT DISTINCT
        SERIES_TICKER AS report_ticker,
        FIRST_VALUE(SERIES_TITLE) OVER (
            PARTITION BY SERIES_TICKER ORDER BY _dlt_load_id DESC
        ) AS series_title,
        CATEGORY AS category
    FROM {{ source("DLT_LANDING", "kalshi_market_metadata") }}
    WHERE SERIES_TICKER IS NOT NULL
    QUALIFY ROW_NUMBER() OVER (PARTITION BY SERIES_TICKER ORDER BY _dlt_load_id DESC) = 1
),

seed_overrides AS (
    SELECT ticker_prefix, category AS override_category
    FROM {{ ref('kalshi_series_ticker_category_overrides') }}
),

market_data_old AS (
    SELECT
        TO_DATE(f.value:date::STRING) AS date,
        f.value:report_ticker::STRING AS report_ticker,
        f.value:ticker_name::STRING   AS ticker_name,
        f.value:daily_volume::NUMBER AS daily_volume,
        f.value:open_interest::NUMBER AS open_interest
    FROM {{ source("PROD_LANDING", "raw_kalshi_market_data") }} t,
        LATERAL FLATTEN(input => t.JSON_RAW) f
    WHERE f.value:report_ticker IS NOT NULL
        AND f.value:ticker_name IS NOT NULL
),

market_data_new AS (
    SELECT
        TO_DATE(t.JSON_RAW:date::STRING) AS date,
        t.JSON_RAW:report_ticker::STRING AS report_ticker,
        t.JSON_RAW:ticker_name::STRING   AS ticker_name,
        t.JSON_RAW:daily_volume::NUMBER AS daily_volume,
        t.JSON_RAW:open_interest::NUMBER AS open_interest
    FROM {{ source("PROD_LANDING", "raw_kalshi_market_data") }} t
    WHERE t.JSON_RAW:date::VARCHAR IS NOT NULL
        AND t.JSON_RAW:report_ticker IS NOT NULL
        AND t.JSON_RAW:ticker_name IS NOT NULL
),

market_data_union AS (
    SELECT * FROM market_data_old
    UNION ALL
    SELECT * FROM market_data_new
),

-- daily_volume is cumulative within a day, so MAX gives the EOD value;
-- OI is taken from the same snapshot to stay internally consistent.
market_data AS (
    SELECT date, report_ticker, daily_volume, open_interest
    FROM market_data_union
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY date, ticker_name
        ORDER BY daily_volume DESC NULLS LAST
    ) = 1
),

seed_resolved AS (
    SELECT
        md_tickers.report_ticker,
        s.override_category
    FROM (SELECT DISTINCT report_ticker FROM market_data) md_tickers
    INNER JOIN seed_overrides s ON md_tickers.report_ticker LIKE s.ticker_prefix || '%'
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY md_tickers.report_ticker
        ORDER BY LENGTH(s.ticker_prefix) DESC
    ) = 1
)

SELECT
    md.date,
    md.report_ticker AS event_id,
    COALESCE(c.series_title, md.report_ticker) AS event_title,
    COALESCE(NULLIF(TRIM(c.category), ''), sr.override_category, 'Other') AS category,
    SUM(md.daily_volume) AS spot_volume,
    SUM(md.open_interest) AS open_interest
FROM market_data md
LEFT JOIN cat c ON md.report_ticker = c.report_ticker
LEFT JOIN seed_resolved sr ON md.report_ticker = sr.report_ticker
GROUP BY 1, 2, 3, 4
