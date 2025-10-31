{{ config(materialized="table", snowflake_warehouse='KALSHI') }}

WITH kalshi_latest_parents AS (
    SELECT _dlt_id
    FROM {{ source("DLT_LANDING", "kalshi_market_metadata") }}
    QUALIFY ROW_NUMBER() OVER (PARTITION BY event_ticker ORDER BY _dlt_load_id DESC) = 1
),
kalshi_submarkets AS (
    SELECT DISTINCT
        CONCAT(ticker, '|', 'kalshi') AS unique_id,
        ticker,
        yes_subtitle,
        no_subtitle,
        yes_bid,
        yes_ask,
        last_price,
        price_delta,
        close_ts,
        open_ts,
        result,
        'kalshi' AS platform,
        _dlt_parent_id AS parent_market_id
    FROM {{ source("DLT_LANDING", "kalshi_market_metadata__markets") }} km
    INNER JOIN kalshi_latest_parents klp
        ON km._dlt_parent_id = klp._dlt_id
), clean_polymarket_markets AS (
    SELECT
        * EXCLUDE extraction_timestamp,
        TO_TIMESTAMP(extraction_timestamp, 'MM/DD/YYYY HH24:MI:SS') AS extraction_timestamp
    FROM {{ source("PROD_LANDING", "raw_polymarket_market_odds") }}
    QUALIFY ROW_NUMBER() OVER (PARTITION BY conditionid ORDER BY TO_TIMESTAMP(extraction_timestamp, 'MM/DD/YYYY HH24:MI:SS') DESC) = 1
), polymarket_latest_markets AS ( -- Need to add filtering because polymarket binary markets with named options (<option1>, <option2>) are one row but multiple options have multiple rows. Separating those binary markets to be Yes/No events for each option as well. This matches Kalshi's logic
    SELECT 
        *,
        COUNT(*) OVER (PARTITION BY PARSE_JSON(events)[0]:ticker::STRING) AS ticker_count
    FROM clean_polymarket_markets
), split_binary_polymarket_rows AS (
    -- Splitting out binary markets with named options into two binary markets with Yes/No options to match Kalshi
    SELECT
        CONCAT(conditionid, '|', 'polymarket', '|', '1') AS unique_id,
        slug AS ticker,
        PARSE_JSON(outcomes)[0]::VARCHAR AS yes_subtitle,
        NULL AS no_subtitle,
        bestbid AS yes_bid,
        bestask AS yes_ask,
        lasttradeprice AS last_price,
        COALESCE(onehourpricechange, onedaypricechange) AS price_delta,
        TRY_TO_TIMESTAMP(closedtime) AS close_ts,
        TRY_TO_TIMESTAMP(createdat) AS open_ts,
        CASE
            WHEN NOT closed THEN ''
            WHEN closed AND parse_json(outcomeprices)[0]::number = 1 THEN 'yes'
            WHEN closed AND parse_json(outcomeprices)[1]::number = 1 THEN 'no'
            ELSE 'draw'
        END AS result,
        'polymarket' AS platform,
        events[0]:ticker::VARCHAR AS parent_market_id,
    FROM polymarket_latest_markets
    WHERE ticker_count = 1
    UNION ALL
    SELECT
        CONCAT(conditionid, '|', 'polymarket', '|', '2') AS unique_id,
        slug AS ticker,
        PARSE_JSON(outcomes)[1]::VARCHAR AS yes_subtitle,
        NULL AS no_subtitle,
        NULL AS yes_bid, -- We don't know the bid/ask on the No side that we're splitting out for the binary option
        NULL AS yes_ask,
        1 - lasttradeprice AS last_price,
        NULL AS price_delta,
        TRY_TO_TIMESTAMP(closedtime) AS close_ts,
        TRY_TO_TIMESTAMP(createdat) AS open_ts,
        CASE -- This should be the opposite of the Yes option
            WHEN NOT closed THEN ''
            WHEN closed AND parse_json(outcomeprices)[1]::number = 1 THEN 'yes'
            WHEN closed AND parse_json(outcomeprices)[0]::number = 1 THEN 'no'
            ELSE 'draw'
        END AS result,
        'polymarket' AS platform,
        events[0]:ticker::VARCHAR AS parent_market_id,
    FROM polymarket_latest_markets
    WHERE ticker_count = 1
    UNION ALL
    -- unioning the polymarket rows which have multiple sub-options
    SELECT
        CONCAT(conditionid, '|', 'polymarket') AS unique_id,
        slug AS ticker,
        groupitemtitle AS yes_subtitle,
        NULL AS no_subtitle,
        bestbid AS yes_bid,
        bestask AS yes_ask,
        lasttradeprice AS last_price,
        COALESCE(onehourpricechange, onedaypricechange) AS price_delta,
        TRY_TO_TIMESTAMP(closedtime) AS close_ts,
        TRY_TO_TIMESTAMP(createdat) AS open_ts,
        CASE
            WHEN NOT closed THEN ''
            WHEN closed AND parse_json(outcomeprices)[0]::number = 1 THEN 'yes'
            WHEN closed AND parse_json(outcomeprices)[1]::number = 1 THEN 'no'
            ELSE 'draw'
        END AS result,
        'polymarket' AS platform,
        events[0]:ticker::VARCHAR AS parent_market_id
    FROM polymarket_latest_markets
    WHERE ticker_count > 1
)
SELECT
    *
FROM kalshi_submarkets
UNION ALL
SELECT
    *
FROM split_binary_polymarket_rows