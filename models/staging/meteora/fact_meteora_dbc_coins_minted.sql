{{
    config(
        materialized="incremental",
        snowflake_warehouse="METEORA",
        unique_key= ["block_timestamp","coins_minted_address"]
    )
}}

With mint AS (
     SELECT 
        block_timestamp,
        tx_id as tx_hash,
        mint as mint,
        mint_amount / POW(10, decimal) as amount,
      FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_mint_actions') }} 
      where mint_authority = 'FhVo3mqL8PW5pH5U2CN4XE33DokiyZnUwuGpH2hmHLuM'
      and mint_amount IS NOT NULL
      {% if is_incremental() %}
        and block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
      {% else %}
        and block_timestamp >= '2025-04-25'
      {% endif %}
),
type as (
    SELECT 
        tx_id as tx_hash,
        CASE
          WHEN a.value::string = '5qWya6UjwWnGVhdSBL3hyZ7B45jbk6Byt1hwd7ohEGXE' 
            OR ai.value::string = '5qWya6UjwWnGVhdSBL3hyZ7B45jbk6Byt1hwd7ohEGXE' THEN 'Believe'
          WHEN a.value::string = '7rtiKSUDLBm59b1SBmD9oajcP8xE64vAGSMbAN5CXy1q'
            OR ai.value::string = '7rtiKSUDLBm59b1SBmD9oajcP8xE64vAGSMbAN5CXy1q' THEN 'Moonshot'
          WHEN a.value::string = 'BAGSB9TpGrZxQbEsrEznv5jXXdwyP6AXerN8aVRiAmcv'
            OR ai.value::string = 'BAGSB9TpGrZxQbEsrEznv5jXXdwyP6AXerN8aVRiAmcv' THEN 'Bags'
          WHEN a.value::string = '8rE9CtCjwhSmbwL5fbJBtRFsS3ohfMcDFeTTC7t4ciUA'
            OR ai.value::string = '8rE9CtCjwhSmbwL5fbJBtRFsS3ohfMcDFeTTC7t4ciUA' THEN 'Jup' 
          WHEN a.value::string = 'HW2Cg9ZYRGZRzXfdgc1pgGxdYduyVvYrYkg1H2PVLo1H'
            OR ai.value::string = 'HW2Cg9ZYRGZRzXfdgc1pgGxdYduyVvYrYkg1H2PVLo1H' THEN 'Time.fun'
          ELSE 'Other'
        END AS type,
        ROW_NUMBER() OVER (PARTITION BY tx_id ORDER BY CASE WHEN type = 'Other' THEN 1 ELSE 0 END, type) as rn
        FROM {{ source('SOLANA_FLIPSIDE', 'fact_events') }} AS fe,
             LATERAL FLATTEN(input => fe.instruction:accounts) a,
             LATERAL FLATTEN(input => fe.inner_instruction:instructions) ii,
             LATERAL FLATTEN(input => ii.value:accounts) ai  
        WHERE (
          LOWER(fe.program_id) = LOWER('dbcij3LWUppWqq96dh6gJWwBifmcGfLSB5D4DuSMaqN')
          OR ai.value::string = 'dbcij3LWUppWqq96dh6gJWwBifmcGfLSB5D4DuSMaqN'
        )
      and a.value IS NOT NULL
      {% if is_incremental() %}
        and block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
      {% else %}
        and block_timestamp >= '2025-04-25'
      {% endif %}
)
SELECT 
    DISTINCT
    block_timestamp,
    t.type,
    m.mint as coins_minted_address
FROM mint m
LEFT JOIN type t
  ON lower(m.tx_hash) = lower(t.tx_hash)
  AND t.rn = 1