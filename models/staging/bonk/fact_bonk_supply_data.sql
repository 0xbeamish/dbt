{{
    config(
        materialized='table',
        snowflake_warehouse='BONK',
    )
}}

WITH dates AS (
  SELECT date
  FROM {{ ref('dim_date_spine') }}
  WHERE date BETWEEN DATE '2023-01-01' AND to_date(sysdate())
),
wallets AS (
  SELECT LOWER(column1) AS addr, 'ec_vesting' AS grp
  FROM VALUES
    ('5SPcyA4X1NyVFshcPPwfAFrM7CwKbw9PJNCmLva5sWUi'), -- Vesting Wallet for EC
    ('6NW3sAEpnZFc3QpPmKSe4hjA1ww2bTAVq6PQnZufXCJX'), -- Vesting Wallet for EC
    ('HGPRkKMUDzytY8MhAzBgxbitXoxsgqGZKUZnk9GSPyjc'), -- Vesting Wallet for EC
    ('9iU8dj5fpSzZWF9V9uaQ9C3YNCVAAiui7DbE6rd6wYD3'), -- Vesting Wallet for EC
    ('8RXBypLsDaU2hoGvawg7dDr9U5WXKoUZFpEoNifVJsLw'), -- Vesting Wallet for EC
    ('9nBfG3bWMpwc8hq4MCJQmHkr97KU78U5zn1eYrueXCt7'), -- Vesting Wallet for EC
    ('8w7eprCZX7zPAJTgnxUA8yf95HrAgrAAg3DUuc4HVSsi'), -- Vesting Wallet for EC
    ('5trZ3EfCCJYN5GbGTxwvj5oD2Ddg9Z5CwQAKw2AuVHTq'), -- Vesting Wallet for EC
    ('9WRGAz6rZhbVq6X6sAjrip3i79nPihGcKiorChJ3Qq8E'), -- Vesting Wallet for EC
    ('T6HQKWhLdKa4GXrLGKtrrsdx6jaqGNWG3MhkRHsomWP'), -- Vesting Wallet for EC
    ('AqYCkrLuuVqRjehq58KjZkPgBnxnDmreZo3Dh6w2xmM4'), -- Vesting Wallet for EC
    ('6K7jLkhBRYMzAqYKqBrS3AUDQP6MCGBmQw8qgSpasEuh'), -- Vesting Wallet for EC
    ('2e4oomdxZ8Sc1RExddtWtE1hKcyGjLGdiv6rirGLcDcM'), -- Vesting Wallet for EC
    ('7pV7YhgUtKc19vxo9trQG4q1Ab8tx6dxb9o6Hcoq2F96'), -- Vesting Wallet for EC
    ('9QWp9N4QVLEHXigz4yggECGiRN6YBL25oB1HreCuxfAD'), -- Vesting Wallet for EC
    ('51Ctg64eDz1Jowhbp9qnkQzujLgfZVi9FFJXAvvq9Vyb'), -- Vesting Wallet for EC
    ('VkwYd5xkEpsfaBNbnDde7uagnALk868LHRAHy5d8Dgx'), -- Vesting Wallet for EC
    ('3k1vPmepfusppKwaGMR96NmXepP9AmSnHLSEzHPLeeGa'), -- Vesting Wallet for EC
    ('BZCR97PLZbFWrzgZVFvFE9NWcop3TSpCKatZPSNmsxHo'), -- Vesting Wallet for EC
    ('Gyb81MHV9EZxnWCoNQJS285qEU9ewM9bnaLFW4PqVBGg') -- Vesting Wallet for EC
  UNION ALL
  SELECT LOWER(column1) AS addr, 'other' AS grp
  FROM VALUES
    ('GTn7C4pRDHxJjVVSLrHsNq3dmzdzqRht1sRPnfENh681'), -- Marketing Multisig
    ('6JZoszTBzkGsskbheswiS6z2LRGckyFY4SpEGiLZqA9p'), -- Bonk Treasury
    ('AGkGWK1R669KDT4FCqgDgK7PgahGJPjD4J9xmVjuL9kn'), -- DAO Multisig (Unlockable via Voting)
    ('7st9z4KvKjpiUPZbrNv1QV4pcACJxZL6K7eoNY25NgtG'), -- Treasury Multisig
    ('2yBBKgCwGdVpo192D8WZeAtqyhyP8DkCMnmTLeVYfKtA'), -- Marketing Hot Wallet 
    ('Ev87h5y8zccyejHM8YwHLrcYifEBhRsCmKwHqC7oqfNk') -- Rewards Wallet
),
matches AS (
  SELECT
    LOWER(f.account_address) AS token_account,
    f.block_timestamp::date AS date,
    f.block_timestamp AS ts,
    f.balance,
    COALESCE(w_owner.grp, w_acct.grp) AS grp
  FROM {{ source('SOLANA_FLIPSIDE', 'fact_token_balances') }} f
  LEFT JOIN wallets w_owner ON LOWER(f.owner) = w_owner.addr
  LEFT JOIN wallets w_acct  ON LOWER(f.account_address) = w_acct.addr
  WHERE LOWER(f.mint) = LOWER('DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263')
    AND (w_owner.addr IS NOT NULL OR w_acct.addr IS NOT NULL)
),
latest_balances AS (
  SELECT
    token_account,
    date,
    ts,
    grp,
    balance,
    ROW_NUMBER() OVER (PARTITION BY token_account, date ORDER BY ts DESC) AS rn
  FROM matches
),
filtered_balances AS (
  SELECT token_account, date, grp, balance
  FROM latest_balances
  WHERE rn = 1
),
resolved_accounts AS (
  SELECT DISTINCT token_account, grp
  FROM filtered_balances
),
calendar AS (
  SELECT d.date, ra.token_account, ra.grp
  FROM dates d
  CROSS JOIN resolved_accounts ra
),
combined AS (
  SELECT c.date, c.token_account, c.grp, fb.balance
  FROM calendar c
  LEFT JOIN filtered_balances fb
    ON c.token_account = fb.token_account AND c.date = fb.date
),
filled AS (
  SELECT
    date,
    grp,
    LAST_VALUE(balance IGNORE NULLS) OVER (
      PARTITION BY token_account ORDER BY date
      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS carried_balance
  FROM combined
),
agg AS (
  SELECT
    date,
    grp,
    SUM(COALESCE(carried_balance,0)) AS bal
  FROM filled
  GROUP BY date, grp
),
pivoted AS (
  SELECT
    date,
    SUM(CASE WHEN grp = 'ec_vesting' THEN bal ELSE 0 END) AS ec_vesting_balance_bonk,
    SUM(CASE WHEN grp = 'other'      THEN bal ELSE 0 END) AS other_balance_bonk
  FROM agg
  GROUP BY date
),
bonk_burns_daily AS (
  SELECT BLOCK_TIMESTAMP::date AS date, SUM(burn_amount / 1e5) AS bonk_burned
  FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_burn_actions') }}
  WHERE LOWER(mint) = LOWER('DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263')
  GROUP BY BLOCK_TIMESTAMP::date
),
bonk_burns AS (
  SELECT
    date,
    SUM(bonk_burned) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_bonk_burned
  FROM bonk_burns_daily
)
SELECT
  p.date,
  100000000000000::NUMBER AS max_supply_native,
  COALESCE(b.cumulative_bonk_burned, 0) AS cumulative_bonk_burned,
  100000000000000 - COALESCE(b.cumulative_bonk_burned, 0) AS total_supply_native,
  COALESCE(p.other_balance_bonk, 0) AS other_balance_bonk,
  (100000000000000 - COALESCE(b.cumulative_bonk_burned, 0)) - COALESCE(p.other_balance_bonk, 0) AS issued_supply_native,
  COALESCE(p.ec_vesting_balance_bonk, 0) AS ec_vesting_balance_bonk,
  ((100000000000000 - COALESCE(b.cumulative_bonk_burned, 0)) - COALESCE(p.other_balance_bonk, 0)) - COALESCE(p.ec_vesting_balance_bonk, 0) AS circulating_supply_native
FROM pivoted p
LEFT JOIN bonk_burns b USING (date)