{{ config(materialized="incremental", snowflake_warehouse="POLYMARKET", unique_key=["date", "condition_id"], ) }}

WITH date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2024-01-01' AND date < to_date(sysdate())
    {% if is_incremental() %}
      AND date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),

raw_fills AS (
    SELECT
        DATE(block_timestamp) AS date,
        decoded_log:orderHash::VARCHAR AS order_hash,
        LOWER(decoded_log:taker::VARCHAR) AS taker_address,
        decoded_log:makerAssetId::VARCHAR AS maker_asset_id,
        decoded_log:takerAssetId::VARCHAR AS taker_asset_id,
        decoded_log:makerAmountFilled::NUMBER AS maker_amount,
        decoded_log:takerAmountFilled::NUMBER AS taker_amount
    FROM {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE LOWER(contract_address) IN (
        LOWER('0x4bfb41d5b3570defd03c39a9a4d8de6bd8b8982e'),
        LOWER('0xc5d563a36ae78145c45a50134d48a1215220f80a')
    )
    AND event_name = 'OrderFilled'
    {% if is_incremental() %}
    AND DATE(block_timestamp) >= (SELECT MIN(date) FROM date_spine)
    {% endif %}
),

per_order AS (
    SELECT *
    FROM raw_fills
    WHERE taker_address IN (
        '0x4bfb41d5b3570defd03c39a9a4d8de6bd8b8982e',
        '0xc5d563a36ae78145c45a50134d48a1215220f80a'
    )
    QUALIFY ROW_NUMBER() OVER (PARTITION BY order_hash ORDER BY date) = 1
),

order_fills AS (
    SELECT
        date,
        CASE
            WHEN maker_asset_id = '0' THEN taker_amount / 1e6
            ELSE maker_amount / 1e6
        END AS notional_volume,
        CASE
            WHEN maker_asset_id = '0' THEN taker_asset_id
            ELSE maker_asset_id
        END AS token_id
    FROM per_order
),

aggregated AS (
    SELECT
        o.date,
        l.condition_id,
        CASE LOWER(l.category)
            WHEN 'weather' THEN 'Climate and weather'
            WHEN 'climate' THEN 'Climate and weather'
            WHEN 'climate and weather' THEN 'Climate and weather'
            WHEN 'business' THEN 'Companies'
            WHEN 'companies' THEN 'Companies'
            WHEN 'earnings' THEN 'Companies'
            WHEN 'crypto' THEN 'Crypto'
            WHEN 'bitcoin' THEN 'Crypto'
            WHEN 'crypto prices' THEN 'Crypto'
            WHEN 'nfts' THEN 'Crypto'
            WHEN 'blockchain' THEN 'Crypto'
            WHEN 'airdrops' THEN 'Crypto'
            WHEN 'memecoins' THEN 'Crypto'
            WHEN 'economy' THEN 'Economics'
            WHEN 'economic policy' THEN 'Economics'
            WHEN 'finance' THEN 'Economics'
            WHEN 'economics' THEN 'Economics'
            WHEN 'jobs' THEN 'Economics'
            WHEN 'inflation' THEN 'Economics'
            WHEN 'fed rates' THEN 'Economics'
            WHEN 'education' THEN 'Education'
            WHEN 'elections' THEN 'Elections'
            WHEN 'global elections' THEN 'Elections'
            WHEN 'entertainment' THEN 'Entertainment'
            WHEN 'culture' THEN 'Entertainment'
            WHEN 'pop-culture' THEN 'Entertainment'
            WHEN 'esports' THEN 'Entertainment'
            WHEN 'celebrities' THEN 'Entertainment'
            WHEN 'youtube' THEN 'Entertainment'
            WHEN 'music' THEN 'Entertainment'
            WHEN 'movies' THEN 'Entertainment'
            WHEN 'chess' THEN 'Entertainment'
            WHEN 'video games' THEN 'Entertainment'
            WHEN 'tweet markets' THEN 'Entertainment'
            WHEN 'awards' THEN 'Entertainment'
            WHEN 'financials' THEN 'Financials'
            WHEN 'ipo' THEN 'Financials'
            WHEN 'stock market' THEN 'Financials'
            WHEN 'health' THEN 'Health'
            WHEN 'medicine' THEN 'Health'
            WHEN 'politics' THEN 'Politics'
            WHEN 'trump' THEN 'Politics'
            WHEN 'biden' THEN 'Politics'
            WHEN 'geopolitics' THEN 'Politics'
            WHEN 'nyc mayor' THEN 'Politics'
            WHEN 'us politics' THEN 'Politics'
            WHEN 'u.s. politics' THEN 'Politics'
            WHEN 'us-current-affairs' THEN 'Politics'
            WHEN 'gaza' THEN 'Politics'
            WHEN 'russia' THEN 'Politics'
            WHEN 'ukraine' THEN 'Politics'
            WHEN 'israel' THEN 'Politics'
            WHEN 'science' THEN 'Science and technology'
            WHEN 'technology' THEN 'Science and technology'
            WHEN 'science and technology' THEN 'Science and technology'
            WHEN 'tech' THEN 'Science and technology'
            WHEN 'ai' THEN 'Science and technology'
            WHEN 'openai' THEN 'Science and technology'
            WHEN 'spacex' THEN 'Science and technology'
            WHEN 'social media' THEN 'Social'
            WHEN 'social' THEN 'Social'
            WHEN 'sports' THEN 'Sports'
            WHEN 'nba' THEN 'Sports'
            WHEN 'nfl' THEN 'Sports'
            WHEN 'mlb' THEN 'Sports'
            WHEN 'soccer' THEN 'Sports'
            WHEN 'la liga' THEN 'Sports'
            WHEN 'champions league' THEN 'Sports'
            WHEN 'cfb' THEN 'Sports'
            WHEN 'f1' THEN 'Sports'
            WHEN 'golf' THEN 'Sports'
            WHEN 'boxing' THEN 'Sports'
            WHEN 'world' THEN 'World'
            WHEN 'geology' THEN 'World'
            WHEN 'religion' THEN 'World'
            WHEN 'pope' THEN 'World'
            WHEN 'transportation' THEN 'Other'
            WHEN 'autonomous vehicles' THEN 'Other'
            WHEN '-' THEN 'Other'
            ELSE COALESCE(l.category, 'Other')
        END AS category,
        l.event_id,
        l.event_title,
        l.question,
        SUM(o.notional_volume) AS spot_volume,
        COUNT(*) AS num_trades
    FROM order_fills o
    INNER JOIN {{ ref("fact_polymarket_gamma_token_lookup") }} l
        ON o.token_id = l.clob_token_id
    GROUP BY 1, 2, 3, 4, 5, 6
)

SELECT
    d.date,
    a.condition_id,
    a.category,
    a.event_id,
    a.event_title,
    a.question,
    a.spot_volume,
    a.num_trades
FROM date_spine d
LEFT JOIN aggregated a ON d.date = a.date
ORDER BY 1, 2
