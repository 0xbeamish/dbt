{{
    config(
        materialized="incremental",
        unique_key=["date","type"],
        snowflake_warehouse="METEORA",
    )
}}

WITH events AS (
  SELECT
    LOWER(e.program_id) AS program_id,
    e.event_type,
    e.succeeded,
    a.value:name::STRING AS account_name,
    a.value:pubkey::STRING AS pubkey
  FROM {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }} e,
       LATERAL FLATTEN(input => e.decoded_accounts) a
  WHERE LOWER(e.program_id) IN (
          LOWER('MERLuDFBMmsHnsBPZw2sDQZHvXFMwp8EdjudcU2HKky'),
          LOWER('24Uqj9JCLxUeoC3hGfh5W3s9FM9uCHDS2SG3LYwBpyTi')
        )
    AND (
      (LOWER(e.program_id) = LOWER('MERLuDFBMmsHnsBPZw2sDQZHvXFMwp8EdjudcU2HKky')
       AND e.event_type ILIKE '%addLiquidity%'
       AND a.value:name::STRING = 'authority')
      OR
      (LOWER(e.program_id) = LOWER('24Uqj9JCLxUeoC3hGfh5W3s9FM9uCHDS2SG3LYwBpyTi')
       AND e.event_type ILIKE '%initialize%'
       AND e.succeeded = TRUE
       AND a.value:name::STRING = 'vault')
    )
    {% if is_incremental() %}
        and block_timestamp::date > (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
),
targets AS (
  SELECT DISTINCT
    LOWER(pubkey) AS owner,
    CASE
      WHEN LOWER(program_id) = LOWER('MERLuDFBMmsHnsBPZw2sDQZHvXFMwp8EdjudcU2HKky') THEN 'mercurial'
      WHEN LOWER(program_id) = LOWER('24Uqj9JCLxUeoC3hGfh5W3s9FM9uCHDS2SG3LYwBpyTi') THEN 'Vault Program'
    END AS type
  FROM events
  UNION ALL
  SELECT LOWER('HLnpSz9h2S4hiLQ43rnSD9XkcUThA7B8hQMKmDaiTLcC') AS owner, 'DAMMv2' AS type
),
balances_daily AS (
  SELECT
      DATE_TRUNC('day', block_timestamp) AS date,
      LOWER(owner) AS owner,
      IFF(mint = 'native_token','So11111111111111111111111111111111111111112', LOWER(mint)) AS token_address,
      balance,
      block_timestamp,
      ROW_NUMBER() OVER (
        PARTITION BY DATE_TRUNC('day', block_timestamp), LOWER(owner), LOWER(mint)
        ORDER BY block_timestamp DESC
      ) AS rn
  FROM {{ source('SOLANA_FLIPSIDE', 'fact_token_balances') }}
  WHERE LOWER(owner) IN (SELECT owner FROM targets)
  {% if is_incremental() %}
        and block_timestamp::date > (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
),
balances_eod AS (
  SELECT
    b.date,
    b.owner,
    b.token_address,
    b.balance,
    t.type
  FROM balances_daily b
  JOIN targets t
    ON t.owner = b.owner
  QUALIFY rn = 1
),
prices_daily AS (
  SELECT
      DATE_TRUNC('day', hour) AS date,
      LOWER(token_address) AS token_address,
      price,
      ROW_NUMBER() OVER (
        PARTITION BY DATE_TRUNC('day', hour), LOWER(token_address)
        ORDER BY hour DESC, IFF(is_verified,1,0) DESC, IFF(is_imputed,1,0) ASC
      ) AS rn
  FROM {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
  WHERE LOWER(blockchain) = 'solana'
    AND COALESCE(is_deprecated, FALSE) = FALSE
),
prices_eod AS (
  SELECT date, token_address, price
  FROM prices_daily
  QUALIFY rn = 1
)
SELECT
  b.date,
  b.type,
  SUM(b.balance * COALESCE(p.price, 0)) AS tvl
FROM balances_eod b
LEFT JOIN prices_eod p
  ON p.date = b.date
 AND p.token_address = b.token_address
GROUP BY 1, 2
ORDER BY 1, 2
