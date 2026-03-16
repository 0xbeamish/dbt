{{
    config(
        materialized="table",
        snowflake_warehouse="LUCK_IO",
    )
}}

WITH gaming_metrics AS (
    SELECT *
    FROM {{ ref('fact_luck_io_gaming_metrics_daily') }}
)

, balance_obs AS (
    SELECT
        date
        , owner
        , mint
        , balance
    FROM {{ ref('fact_luck_io_balance_observations') }}
)

, raw_prices AS (
    SELECT
        hour::date AS day
        , token_address AS mint
        , AVG(price) AS price_usd
    FROM {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    WHERE
        blockchain = 'solana'
        AND token_address IN (SELECT DISTINCT mint FROM balance_obs)
    GROUP BY 1, 2
)

, owners_mints AS (
    SELECT DISTINCT
        owner
        , mint
    FROM balance_obs
)

, date_spine AS (
    SELECT date
    FROM {{ ref('dim_date_spine') }}
    WHERE
        date BETWEEN (SELECT MIN(date) FROM balance_obs
        ) AND (TO_DATE(SYSDATE()) - 1)
)

, all_days AS (
    SELECT
        d.date
        , om.owner
        , om.mint
    FROM date_spine AS d
    CROSS JOIN owners_mints AS om
)

, filled_balances AS (
    SELECT
        a.date
        , a.owner
        , a.mint
        , LAST_VALUE(obs.balance) IGNORE NULLS OVER (
            PARTITION BY a.owner, a.mint
            ORDER BY a.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS balance
    FROM all_days AS a
    LEFT JOIN balance_obs AS obs
        ON a.date = obs.date AND a.owner = obs.owner AND a.mint = obs.mint
)

, balances_by_day_mint AS (
    SELECT
        date
        , mint
        , SUM(balance) AS balance
    FROM filled_balances
    GROUP BY 1, 2
)

, mints AS (
    SELECT DISTINCT mint FROM balances_by_day_mint
)

, price_spine AS (
    SELECT
        d.date
        , m.mint
    FROM date_spine AS d
    CROSS JOIN mints AS m
)

, filled_prices AS (
    SELECT
        ps.date
        , ps.mint
        , LAST_VALUE(rp.price_usd) IGNORE NULLS OVER (
            PARTITION BY ps.mint
            ORDER BY ps.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS price_usd
    FROM price_spine AS ps
    LEFT JOIN raw_prices AS rp
        ON ps.date = rp.day AND ps.mint = rp.mint
)

, bankroll_by_day AS (
    SELECT
        b.date
        , SUM(b.balance * fp.price_usd) AS bankroll_usd
    FROM balances_by_day_mint AS b
    LEFT JOIN filled_prices AS fp
        ON b.date = fp.date AND b.mint = fp.mint
    GROUP BY 1
)

SELECT
    d.day
    , d.active_players
    , d.winners
    , d.losers
    , ROUND(d.volume_usd, 2) AS volume_usd
    , ROUND(d.casino_margin_usd, 2) AS casino_margin_usd
    , ROUND(100 * d.casino_margin_usd / NULLIF(d.volume_usd, 0), 2)
        AS casino_win_rate_by_volume_pct
    , ROUND(100 * d.wins_usd / NULLIF(d.losses_usd + d.wins_usd, 0), 2)
        AS rtp_pct
    , ROUND(d.losses_usd / NULLIF(d.wins_usd, 0), 4) AS loss_win_ratio
    , ROUND(b.bankroll_usd, 2) AS bankroll_usd
FROM gaming_metrics AS d
LEFT JOIN bankroll_by_day AS b
    ON d.day = b.date
ORDER BY d.day
