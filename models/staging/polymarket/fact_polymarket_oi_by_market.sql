{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        unique_key=["date", "condition_id"],
        incremental_strategy="merge"
    )
}}

-- Price = COALESCE of three sources, in order of preference:
--   1. fact_polymarket_token_prices_daily  → forward-filled last SELL fill (the
--      primary, most accurate source for tokens that trade on the order book)
--   2. Resolved-market pin                 → IFF(winner, 1, 0) for closed markets
--      where the token never traded but the outcome is known
--   3. fact_polymarket_market_metadata.price → the Gamma API price snapshot
--      (used for open markets with positions but no order-book SELL — minted
--      via splits / OTC and never sold)
--
-- Without sources 2 and 3 the INNER JOIN on token_prices_daily silently drops
-- ~492K tokens with positions on a given day and OI undercounts TVL by ~10-15%.
-- Source 3 is a flat snapshot (not per-day) so historical OI for these tokens
-- is approximated by the latest known metadata price; this is an explicit
-- trade-off — the alternative is dropping them entirely.
WITH meta_dedup AS (
    SELECT
        token_id,
        closed,
        winner,
        end_date,
        price AS meta_price
    FROM {{ ref("fact_polymarket_market_metadata") }}
    WHERE token_id IS NOT NULL
    QUALIFY ROW_NUMBER() OVER (PARTITION BY token_id ORDER BY extraction_timestamp DESC NULLS LAST) = 1
)

SELECT
    p.date,
    g.condition_id,
    CASE LOWER(g.category)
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
        ELSE COALESCE(g.category, 'Other')
    END AS category,
    COALESCE(g.event_id, g.condition_id) AS event_id,
    COALESCE(g.event_title, g.condition_id) AS event_title,
    SUM(p.balance * COALESCE(
        pr.token_price,
        CASE
            WHEN m.closed = TRUE
             AND m.winner IS NOT NULL
             AND m.end_date IS NOT NULL
             AND p.date >= m.end_date
                THEN IFF(m.winner, 1::FLOAT, 0::FLOAT)
        END,
        m.meta_price
    )) AS open_interest
FROM {{ ref("fact_polymarket_positions") }} p
INNER JOIN {{ ref("fact_polymarket_gamma_token_lookup") }} g
    ON p.token_id = g.clob_token_id
LEFT JOIN {{ ref("fact_polymarket_token_prices_daily") }} pr
    ON p.token_id = pr.clob_token_id
   AND p.date = pr.date
LEFT JOIN meta_dedup m
    ON p.token_id = m.token_id
{% if is_incremental() %}
WHERE p.date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
GROUP BY 1, 2, 3, 4, 5
