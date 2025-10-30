{{
    config(
        materialized="table",
        snowflake_warehouse="LUCK_IO",
    )
}}


WITH player_addrs AS (
  SELECT
    'yYWjk6ycNwCPYAjqykJYYDK12geW9JBRi3RqZHu4Rmt' AS casino_treasury,
    'E1f2ZX387tP8MJweeVRqhrShs8Ge8hpZnJeNGEFKQ7kN' AS upgrade_authority,
    '4pjbtQCpaXFrmT7wcfuCQnAWLCUhRuK9CKQyvou1F5xo' AS casino_program
),

raw_prices AS (
  SELECT
    HOUR::date AS day,
    TOKEN_ADDRESS AS mint,
    AVG(PRICE) AS price_usd
  FROM {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
  WHERE BLOCKCHAIN = 'solana'
  GROUP BY 1,2
),

base AS (
  SELECT
    f.BLOCK_TIMESTAMP::date AS day,
    f.TX_FROM,
    f.TX_TO,
    f.MINT,
    f.AMOUNT
  FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} f, player_addrs a
  WHERE f.TX_FROM = a.casino_treasury OR f.TX_TO = a.casino_treasury
),

valued AS (
  SELECT
    b.day,
    b.TX_FROM,
    b.TX_TO,
    b.MINT,
    b.AMOUNT * COALESCE(p.price_usd, 0) AS amount_usd
  FROM base b
  LEFT JOIN raw_prices p
    ON p.day = b.day AND p.mint = b.MINT
),

labeled AS (
  SELECT
    v.day,
    CASE
      WHEN v.TX_TO = a.casino_treasury AND v.TX_FROM <> a.casino_treasury THEN v.TX_FROM
      WHEN v.TX_FROM = a.casino_treasury AND v.TX_TO   <> a.casino_treasury THEN v.TX_TO
      ELSE NULL
    END AS user_address,
    CASE
      WHEN v.TX_TO = a.casino_treasury THEN 'player_loss'
      WHEN v.TX_FROM = a.casino_treasury THEN 'player_win'
      ELSE NULL
    END AS side,
    v.amount_usd
  FROM valued v
  JOIN player_addrs a ON 1=1
),

filtered AS (
  SELECT
    day,
    user_address,
    side,
    amount_usd
  FROM labeled, player_addrs a
  WHERE user_address IS NOT NULL
    AND user_address NOT IN (a.upgrade_authority, a.casino_program, a.casino_treasury)
    AND user_address NOT LIKE 'proov%'
    AND user_address NOT LIKE '1111%'
),

user_day AS (
  SELECT
    day,
    user_address,
    SUM(CASE WHEN side = 'player_loss' THEN amount_usd ELSE 0 END) AS losses_usd,
    SUM(CASE WHEN side = 'player_win'  THEN amount_usd ELSE 0 END) AS wins_usd
  FROM filtered
  GROUP BY 1,2
),

daily AS (
  SELECT
    day,
    SUM(losses_usd) AS losses_usd,
    SUM(wins_usd)   AS wins_usd,
    SUM(losses_usd + wins_usd) AS volume_usd,
    SUM(losses_usd - wins_usd) AS casino_margin_usd,
    COUNT(DISTINCT CASE WHEN (losses_usd + wins_usd) > 0 THEN user_address END) AS active_players,
    COUNT(DISTINCT CASE WHEN (wins_usd - losses_usd) > 0 THEN user_address END) AS winners,
    COUNT(DISTINCT CASE WHEN (wins_usd - losses_usd) < 0 THEN user_address END) AS losers
  FROM user_day
  GROUP BY 1
),

balance_addresses AS (
  SELECT column1 AS owner
  FROM VALUES
    ('E1f2ZX387tP8MJweeVRqhrShs8Ge8hpZnJeNGEFKQ7kN'),
    ('4xMajQJ7GSyUpRK2iyaQDN8vHnZpow8NZWuPjeWoYYBc'),
    ('yYWjk6ycNwCPYAjqykJYYDK12geW9JBRi3RqZHu4Rmt')
),

base_balances AS (
  SELECT
    BLOCK_TIMESTAMP::date AS date,
    owner,
    mint,
    balance,
    ROW_NUMBER() OVER (
      PARTITION BY BLOCK_TIMESTAMP::date, owner, mint
      ORDER BY BLOCK_TIMESTAMP DESC
    ) AS rn
  FROM {{ source('SOLANA_FLIPSIDE', 'fact_token_balances') }}
  WHERE owner IN (SELECT owner FROM balance_addresses)
),

daily_latest AS (
  SELECT date, owner, mint, balance
  FROM base_balances
  QUALIFY rn = 1
),

owners_mints AS (
  SELECT DISTINCT owner, mint FROM daily_latest
),

date_spine AS (
  SELECT date
  FROM PC_DBT_DB.PROD.DIM_DATE_SPINE
  WHERE date BETWEEN (SELECT MIN(date) FROM daily_latest) AND (TO_DATE(SYSDATE()) - 1)
),

all_days AS (
  SELECT d.date, om.owner, om.mint
  FROM date_spine d
  CROSS JOIN owners_mints om
),

filled_balances AS (
  SELECT
    a.date,
    a.owner,
    a.mint,
    LAST_VALUE(dl.balance) IGNORE NULLS OVER (
      PARTITION BY a.owner, a.mint
      ORDER BY a.date
      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS balance
  FROM all_days a
  LEFT JOIN daily_latest dl
    ON a.date = dl.date AND a.owner = dl.owner AND a.mint = dl.mint
),

balances_by_day_mint AS (
  SELECT
    date,
    mint,
    SUM(balance) AS balance
  FROM filled_balances
  GROUP BY 1,2
),

mints AS (
  SELECT DISTINCT mint FROM balances_by_day_mint
),

price_spine AS (
  SELECT d.date, m.mint
  FROM date_spine d
  CROSS JOIN mints m
),

filled_prices AS (
  SELECT
    ps.date,
    ps.mint,
    LAST_VALUE(rp.price_usd) IGNORE NULLS OVER (
      PARTITION BY ps.mint
      ORDER BY ps.date
      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS price_usd
  FROM price_spine ps
  LEFT JOIN raw_prices rp
    ON ps.date = rp.day AND ps.mint = rp.mint
),

bankroll_by_day AS (
  SELECT
    b.date,
    SUM(b.balance * fp.price_usd) AS bankroll_usd
  FROM balances_by_day_mint b
  LEFT JOIN filled_prices fp
    ON b.date = fp.date AND b.mint = fp.mint
  GROUP BY 1
)

SELECT
  d.day,
  ROUND(d.volume_usd, 2) AS volume_usd,
  ROUND(d.casino_margin_usd, 2)  AS casino_margin_usd,
  d.active_players,
  d.winners,
  d.losers,
  ROUND(100 * d.casino_margin_usd / NULLIF(d.volume_usd, 0), 2) AS casino_win_rate_by_volume_pct,
  ROUND(100 * d.wins_usd / NULLIF(d.losses_usd + d.wins_usd, 0), 2) AS rtp_pct,
  ROUND(d.losses_usd / NULLIF(d.wins_usd, 0), 4) AS loss_win_ratio,
  ROUND(b.bankroll_usd, 2) AS bankroll_usd
FROM daily d
LEFT JOIN bankroll_by_day b
  ON b.date = d.day
ORDER BY d.day




