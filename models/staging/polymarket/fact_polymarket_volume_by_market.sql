{{ config(
    materialized="incremental",
    snowflake_warehouse="POLYMARKET",
    unique_key=["date", "condition_id"],
    incremental_strategy="delete+insert",
    incremental_predicates=["DBT_INTERNAL_DEST.date >= dateadd(day, -14, sysdate())"]
) }}

WITH date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2024-01-01' AND date < to_date(sysdate())
    {% if is_incremental() %}
      AND date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),

per_order AS (
    SELECT
        DATE(fill_timestamp) AS date,
        order_hash,
        side,
        token_id,
        maker_amount_filled,
        taker_amount_filled
    FROM {{ ref("fact_polymarket_order_filled") }}
    WHERE taker_address IN (
        '0x4bfb41d5b3570defd03c39a9a4d8de6bd8b8982e',
        '0xc5d563a36ae78145c45a50134d48a1215220f80a',
        '0xe111180000d2663c0091e4f400237545b87b996b',
        '0xe2222d279d744050d28e00520010520000310f59'
    )
    {% if is_incremental() %}
    AND DATE(fill_timestamp) >= (SELECT MIN(date) FROM date_spine)
    {% endif %}
    -- Keep one fill per (order_hash, date). Polymarket emits OrderFilled twice per match (taker side + maker side);
    -- the taker_address filter above keeps only the exchange-as-taker side, but a single order can still fill multiple
    -- times on the same day across different events, and we count each order at most once per day to mirror the existing
    -- prod incremental behavior. Partitioning by date is necessary because under full-refresh the cross-day partition
    -- would over-deduplicate orders that filled across multiple days.
    QUALIFY ROW_NUMBER() OVER (PARTITION BY order_hash, DATE(fill_timestamp) ORDER BY fill_timestamp) = 1
),

order_fills AS (
    SELECT
        date,
        -- notional volume = number of outcome tokens (shares) traded, in 1e6 units
        CASE
            WHEN side = 'BUY' THEN taker_amount_filled / 1e6
            ELSE maker_amount_filled / 1e6
        END AS notional_volume,
        token_id
    FROM per_order
),

gamma_token_lookup AS (
    SELECT
        TRY_TO_DOUBLE(clob_token_id)::VARCHAR AS token_id_lossy,
        condition_id,
        category,
        event_id,
        event_title,
        question
    FROM {{ ref("fact_polymarket_gamma_token_lookup") }}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY TRY_TO_DOUBLE(clob_token_id)::VARCHAR
        ORDER BY clob_token_id
    ) = 1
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
    INNER JOIN gamma_token_lookup l
        ON o.token_id = l.token_id_lossy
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
