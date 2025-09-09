{{ config(
    materialized="incremental", 
    snowflake_warehouse="HELIUM",
    incremental_strategy="merge",
    unique_key=['date', 'owner']
) }}

WITH wallets AS (
  -- Helium Vault Authority
  SELECT column1 AS addr, 'helium_vault_authority' AS grp
  FROM VALUES
    ('4UiT93tyCivCHetditvH15wqWxYrHcoPWzQiKDQYF7Uo') -- Helium Vault Authority on solscan
  
  UNION ALL
  
  -- Foundation Distribution wallets (excluding Vault Authority)
  SELECT column1 AS addr, 'foundation' AS grp
  FROM VALUES
    ('73zsmmqCXjvHHhNSib26Y8p3jYiH3UUuyKv71RJDnctW'), -- Recipient of HNT mints, owned by Helium Circuit Breaker program
    ('AguTdjmW5SkhepT9qsKsj29SEqiVKsJchsap6Kma9i98')  -- Recipient of HNT mints pre-1-29-2025, owned by Helium Circuit Breaker program
  
  UNION ALL
  
  -- Locked Supply wallets
  SELECT column1 AS addr, 'locked' AS grp
  FROM VALUES
    ('95Ek4ksfv3LgWgH7oKdxXRkYVrRwmLLgxRwixtqQpxMa')  -- Helium Voter Stake Registry
),

-- Date spine with incremental logic
dates AS (
  SELECT date
  FROM {{ ref("dim_date_spine") }}
  {% if is_incremental() %}
  -- For incremental: process last 3 days plus any new days
  WHERE date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    AND date <= CURRENT_DATE()
  {% else %}
  -- For full refresh: all historical dates
  WHERE date BETWEEN DATE '2023-01-01' AND CURRENT_DATE()
  {% endif %}
),

-- Get latest balance per owner per day in one pass
daily_balances AS (
  SELECT
    f.block_timestamp::date AS date,
    f.owner AS owner,
    w.grp,
    f.balance,
    ROW_NUMBER() OVER (PARTITION BY f.owner, f.block_timestamp::date ORDER BY f.block_timestamp DESC) AS rn
  FROM {{ source("SOLANA_FLIPSIDE", "fact_token_balances") }} f
  INNER JOIN wallets w ON f.owner = w.addr  -- Only look at owner addresses
  WHERE f.mint = 'hntyVP6YFm1Hg25TN9WGLqM12b8TQmcknKrdu1oxWux'  -- HNT mint address
    AND f.block_timestamp::date >= DATE '2023-01-01'
    {% if is_incremental() %}
    -- Get balance changes from 3 days back
    AND f.block_timestamp::date >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
),

latest_daily AS (
  SELECT date, owner, grp, balance
  FROM daily_balances
  WHERE rn = 1
),

-- Create calendar grid for the processing window
owner_calendar AS (
  SELECT d.date, w.addr AS owner, w.grp
  FROM dates d
  CROSS JOIN wallets w
),

{% if is_incremental() %}
-- For incremental runs: get the last known balance for each owner before our processing window
last_known_balances AS (
  SELECT 
    owner,
    account_category,
    hnt_balance as last_balance
  FROM {{ this }}
  WHERE date = (SELECT DATEADD('day', -4, MAX(date)) FROM {{ this }})
),
{% endif %}

-- Forward fill balances
filled AS (
  SELECT
    c.date,
    c.owner,
    c.grp AS account_category,
    {% if is_incremental() %}
    -- Use last known balance as starting point for forward fill
    COALESCE(
      LAST_VALUE(b.balance IGNORE NULLS) OVER (
        PARTITION BY c.owner ORDER BY c.date
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
      ),
      lkb.last_balance,
      0
    ) AS hnt_balance
    {% else %}
    -- Full refresh: standard forward fill from beginning
    LAST_VALUE(b.balance IGNORE NULLS) OVER (
      PARTITION BY c.owner ORDER BY c.date
      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS hnt_balance
    {% endif %}
  FROM owner_calendar c
  LEFT JOIN latest_daily b
    ON c.owner = b.owner AND c.date = b.date
  {% if is_incremental() %}
  LEFT JOIN last_known_balances lkb
    ON c.owner = lkb.owner
  {% endif %}
)

-- Final output with one row per day per owner
SELECT
  date,
  owner,
  account_category,
  COALESCE(hnt_balance, 0) AS hnt_balance
FROM filled
ORDER BY date, account_category, owner