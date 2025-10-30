{{
    config(
        materialized="incremental",
        unique_key="date",
        snowflake_warehouse="METEORA",
    )
}}

WITH addr AS (
  SELECT DISTINCT LOWER(a.value:"pubkey"::STRING) AS fee_account
  FROM {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }} e,
       LATERAL FLATTEN(input => e.decoded_accounts) a
  WHERE LOWER(e.program_id) = LOWER('Eo7WjKq67rjJQSZxS6z3YkapzY3eMj6Xy8X5EQVn5UaB')
    AND e.succeeded = TRUE
    AND e.event_type ILIKE '%swap%'
    AND a.value:"name"::STRING = 'protocolTokenFee'
    {% if is_incremental() %}
        and DATE(block_timestamp) > (
        select dateadd(day, -3, max(date)) 
        from {{ this }}
        )
    {% endif %}
),
owner_acc AS (
  SELECT DISTINCT LOWER(o.owner) AS owner
  FROM {{ ref('fact_solana_token_account_to_mint') }} o
  JOIN addr ON LOWER(o.account_address) = lower(addr.fee_account)
),
transfers_in AS (
  SELECT
      DATE_TRUNC('day', t.block_timestamp)::date AS date,
      tx_hash,
      LOWER(t.FROM_ADDRESS) AS tx_from,
      LOWER(t.TO_ADDRESS)   AS tx_to,
      LOWER(t.TOKEN_ADDRESS)    AS token_address,
      t.AMOUNT         AS amount,
      AMOUNT_USD
  FROM {{ ref('fact_solana_token_transfers_filtered') }} t
  WHERE LOWER(t.TO_ADDRESS) IN (SELECT owner FROM owner_acc)
    AND t.amount > 0
    AND LOWER(t.FROM_ADDRESS) <> LOWER(t.TO_ADDRESS)
    {% if is_incremental() %}
     and DATE(block_timestamp) > (
      select dateadd(day, -3, max(date)) 
      from {{ this }}
    )
  {% endif %}
),
agg as (
    SELECT
        date,
        tx_hash,
        tx_from,
        tx_to,
        token_address,
        MIN(amount) AS amount,
        MIN(AMOUNT_USD) as amount_usd
    FROM transfers_in
    GROUP BY 1,2,3,4,5
    ORDER BY 1,2,3,4,5
)
SELECT 
    date,
    SUM(amount_usd) as protocol_fees_usd
FROM agg
group by 1