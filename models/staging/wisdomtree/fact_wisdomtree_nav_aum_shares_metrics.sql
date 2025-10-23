{{config(materialized="table",snowflake_warehouse="WISDOMTREE")}}

WITH backfill_max_date AS (
    SELECT MAX(extraction_date) AS max_date
    FROM {{ source("PROD_LANDING", "raw_wisdomtree_backfill_data") }}
)
, extracted_data AS (
    SELECT
        value:dt::date AS date
        , value:name::string AS name
        , value:ticker::string AS ticker
        , value:nav::float AS nav
        , value:navDelta::float AS nav_delta
        , value:navDeltaPCT::float AS nav_delta_pct
        , value:aum::float AS aum
        , value:sharesOutstanding::float AS shares_outstanding
        , extraction_date
    FROM {{ source("PROD_LANDING", "raw_wisdomtree_backfill_data") }}, 
        LATERAL FLATTEN(input => parse_json(source_json))
    WHERE extraction_date = (SELECT max_date FROM backfill_max_date)

    UNION ALL 

    SELECT
        value:dt::date AS date
        , value:name::string AS name
        , value:ticker::string AS ticker
        , value:nav::float AS nav
        , value:navDelta::float AS nav_delta
        , value:navDeltaPCT::float AS nav_delta_pct
        , value:aum::float AS aum
        , value:sharesOutstanding::float AS shares_outstanding
        , extraction_date
    FROM {{ source("PROD_LANDING", "raw_wisdomtree_tokenized_funds_daily") }},
        LATERAL FLATTEN(input => parse_json(source_json))
)
, latest_data AS (
    SELECT * 
    FROM extracted_data
    QUALIFY ROW_NUMBER() OVER (PARTITION BY date, ticker ORDER BY extraction_date DESC) = 1
)
, date_ticker_chain_spine AS (
    SELECT 
        date,
        ticker
    FROM {{ ref('dim_date_spine') }}
    CROSS JOIN (
        SELECT DISTINCT ticker FROM latest_data
    )
    WHERE date >= (SELECT MIN(date) FROM latest_data) AND date < to_date(sysdate())
)

SELECT
    dtc.date,
    dtc.ticker,
    LAST_VALUE(ld.name IGNORE NULLS) 
        OVER (PARTITION BY dtc.ticker ORDER BY dtc.date ASC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS name,
    LAST_VALUE(ld.nav IGNORE NULLS) 
        OVER (PARTITION BY dtc.ticker ORDER BY dtc.date ASC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS nav,
    LAST_VALUE(ld.nav_delta IGNORE NULLS) 
        OVER (PARTITION BY dtc.ticker ORDER BY dtc.date ASC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS nav_delta,
    LAST_VALUE(ld.nav_delta_pct IGNORE NULLS) 
        OVER (PARTITION BY dtc.ticker ORDER BY dtc.date ASC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS nav_delta_pct,
    LAST_VALUE(ld.aum IGNORE NULLS) 
        OVER (PARTITION BY dtc.ticker ORDER BY dtc.date ASC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS aum,
    LAST_VALUE(ld.shares_outstanding IGNORE NULLS) 
        OVER (PARTITION BY dtc.ticker ORDER BY dtc.date ASC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS shares_outstanding
FROM date_ticker_chain_spine dtc
LEFT JOIN latest_data ld 
    ON dtc.date = ld.date 
   AND dtc.ticker = ld.ticker
