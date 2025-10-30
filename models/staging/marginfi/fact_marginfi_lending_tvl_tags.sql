{{
    config(
        materialized="table",
        snowflake_warehouse="SOLANA_2XLG"
    )
}}

-- Marginfi TVL vault token accounts (Solana)
WITH base AS (
  SELECT *
  FROM {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }} t
  WHERE t.program_id = 'MFv2hWf31Z9kbCa1snEPYctwafyhdvnV7FZnsebVacA'
    AND t.succeeded = TRUE
),

-- Map each Bank PDA to its mint & group (from AddBank)
add_bank AS (
  SELECT
    e.tx_id,
    MAX(IFF(acc.value:name::string = 'bank',         acc.value:pubkey::string, NULL)) AS bank,
    MAX(IFF(acc.value:name::string = 'bankMint',     acc.value:pubkey::string, NULL)) AS bank_mint,
    MAX(IFF(acc.value:name::string = 'marginfiGroup',acc.value:pubkey::string, NULL)) AS marginfi_group
  FROM base e,
       LATERAL FLATTEN(input => COALESCE(e.decoded_accounts, PARSE_JSON('[]'))) acc
  WHERE LOWER(e.event_type) = 'lendingpooladdbank'
  GROUP BY e.tx_id
),

bank_to_mint AS (
  SELECT bank, ANY_VALUE(bank_mint) AS bank_mint, ANY_VALUE(marginfi_group) AS marginfi_group
  FROM add_bank
  WHERE bank IS NOT NULL
  GROUP BY bank
),

-- All accounts per event
flat AS (
  SELECT
    LOWER(e.event_type)              AS event_type,
    e.block_timestamp,
    e.tx_id,
    acc.value:name::string           AS account_name,
    acc.value:pubkey::string         AS address
  FROM base e,
       LATERAL FLATTEN(input => COALESCE(e.decoded_accounts, PARSE_JSON('[]'))) acc
),

-- Extract the Bank PDA referenced in each event (to join to mint)
event_bank AS (
  SELECT
    e.tx_id,
    MAX(IFF(a.value:name::string = 'bank', a.value:pubkey::string, NULL)) AS bank
  FROM base e,
       LATERAL FLATTEN(input => COALESCE(e.decoded_accounts, PARSE_JSON('[]'))) a
  GROUP BY e.tx_id
),

-- Keep only liquidity vault token accounts (TVL)
tvl_candidates AS (
  SELECT
    f.address,
    LOWER(f.account_name) AS role,
    eb.bank,
    MIN(f.block_timestamp) AS first_seen,
    MAX(f.block_timestamp) AS last_seen
  FROM flat f
  LEFT JOIN event_bank eb USING (tx_id)
  WHERE LOWER(f.account_name) IN ('bankliquidityvault','liquidityvault')
  GROUP BY f.address, LOWER(f.account_name), eb.bank
),

dedup AS (
  SELECT
    address,
    ANY_VALUE(role)        AS role,
    ANY_VALUE(bank)        AS bank,
    MIN(first_seen)        AS first_seen,
    MAX(last_seen)         AS last_seen
  FROM tvl_candidates
  GROUP BY address
)

SELECT
  d.address,                                        -- SPL token account that holds TVL
  IFF(role = 'bankliquidityvault',
      'MarginFi Bank Liquidity Vault',
      'MarginFi Liquidity Vault')                   AS name,
  'marginfi'                                        AS artemis_application_id,
  'solana'                                          AS chain,
  NULL                                              AS is_token,
  NULL                                              AS is_fungible,
  'lending_pool'                                    AS type,
  d.last_seen                                       AS last_updated
FROM dedup d
LEFT JOIN bank_to_mint btm
  ON d.bank = btm.bank
ORDER BY name, address
