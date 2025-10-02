{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
    )
}}

WITH base AS (
  SELECT
      e.block_timestamp
    , e.signers
    , mint_acc.value:pubkey::string AS coins_minted_address
  FROM solana_flipside.core.ez_events_decoded AS e,
       LATERAL FLATTEN(input => e.decoded_instruction:accounts) AS mint_auth,
       LATERAL FLATTEN(input => e.decoded_instruction:accounts) AS mint_acc
  WHERE e.program_id = 'metaqbxxUerdq28cj1RbAWkYQm3ybzjb6a8bt518x1s'
    AND mint_auth.value:name::string = 'mintAuthority'
    AND mint_auth.value:pubkey::string = 'FhVo3mqL8PW5pH5U2CN4XE33DokiyZnUwuGpH2hmHLuM' -- Meteora
    AND mint_acc.value:name::string = 'mint'
)
SELECT
    block_timestamp
  , coins_minted_address
  , CASE
      WHEN signers[0]::string = '5qWya6UjwWnGVhdSBL3hyZ7B45jbk6Byt1hwd7ohEGXE' THEN 1000000000
      WHEN signers[0]::string = '7rtiKSUDLBm59b1SBmD9oajcP8xE64vAGSMbAN5CXy1q' THEN 1000000000
      WHEN signers[0]::string = 'BAGSB9TpGrZxQbEsrEznv5jXXdwyP6AXerN8aVRiAmcv' THEN 1000000000
      WHEN signers[3]::string = '8rE9CtCjwhSmbwL5fbJBtRFsS3ohfMcDFeTTC7t4ciUA' THEN 100000000
      WHEN signers[0]::string = 'HW2Cg9ZYRGZRzXfdgc1pgGxdYduyVvYrYkg1H2PVLo1H' THEN 100000
      ELSE 1000000000
    END AS supply
  , CASE
      WHEN signers[0]::string = '5qWya6UjwWnGVhdSBL3hyZ7B45jbk6Byt1hwd7ohEGXE' THEN 'Believe'
      WHEN signers[0]::string = '7rtiKSUDLBm59b1SBmD9oajcP8xE64vAGSMbAN5CXy1q' THEN 'Moonshot'
      WHEN signers[0]::string = 'BAGSB9TpGrZxQbEsrEznv5jXXdwyP6AXerN8aVRiAmcv' THEN 'Bags'
      WHEN signers[3]::string = '8rE9CtCjwhSmbwL5fbJBtRFsS3ohfMcDFeTTC7t4ciUA' THEN 'Jup' 
      WHEN signers[0]::string = 'HW2Cg9ZYRGZRzXfdgc1pgGxdYduyVvYrYkg1H2PVLo1H' THEN 'Time.fun'
      ELSE 'Other'
    END AS type
FROM base
ORDER BY block_timestamp DESC