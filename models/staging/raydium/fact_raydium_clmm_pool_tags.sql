{{
    config(
        materialized="table",
        snowflake_warehouse="RAYDIUM"
    )
}}

-- Extract Raydium CLMM CreatePool events and emit two vault tag rows per pool
-- Output schema must be: address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated

with cp as (
  select
      t.block_timestamp,
      t.tx_id,
      /* extract by account name from DECODED_ACCOUNTS */
      max(iff(lower(a.value:name::string) in ('poolstate','pool_state'), a.value:pubkey::string, null)) as pool_id,
      max(iff(lower(a.value:name::string) in ('tokenmint0','token_mint0','token_mint_0'), a.value:pubkey::string, null)) as token_mint_0,
      max(iff(lower(a.value:name::string) in ('tokenmint1','token_mint1','token_mint_1'), a.value:pubkey::string, null)) as token_mint_1,
      max(iff(lower(a.value:name::string) in ('tokenvault0','token_vault0','token_vault_0'), a.value:pubkey::string, null)) as token_vault_0,
      max(iff(lower(a.value:name::string) in ('tokenvault1','token_vault1','token_vault_1'), a.value:pubkey::string, null)) as token_vault_1,
      max(iff(lower(a.value:name::string) in ('ammconfig','amm_config'), a.value:pubkey::string, null)) as amm_config
  from {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }} as t,
       lateral flatten(input => t.DECODED_ACCOUNTS) a
  where t.PROGRAM_ID = 'CAMMCzo5YL8w4VFF8KVHrK22GGUsp5VTaW7grrKgrWqK'
    and lower(t.EVENT_TYPE) = 'createpool'
    and t.SUCCEEDED = true
  group by 1,2
),

per_pool as (
  select
      pool_id,
      any_value(token_mint_0) as token_mint_0,
      any_value(token_mint_1) as token_mint_1,
      any_value(token_vault_0) as token_vault_0,
      any_value(token_vault_1) as token_vault_1,
      any_value(amm_config)    as amm_config,
      min(block_timestamp)     as first_seen,
      max(block_timestamp)     as last_seen
  from cp
  where pool_id is not null
    and token_vault_0 is not null
    and token_vault_1 is not null
  group by pool_id
),

final_tags as (
  select
      token_vault_0 as address,
      'Raydium CLMM Vault: ' || substr(token_mint_0,1,6) || '-' || substr(token_mint_1,1,6) || ' (A)' as name,
      'raydium' as artemis_application_id,
      'solana' as chain,
      null as is_token,
      null as is_fungible,
      'spot_pool' as type,
      last_seen as last_updated
  from per_pool
  union all
  select
      token_vault_1 as address,
      'Raydium CLMM Vault: ' || substr(token_mint_0,1,6) || '-' || substr(token_mint_1,1,6) || ' (B)' as name,
      'raydium' as artemis_application_id,
      'solana' as chain,
      null as is_token,
      null as is_fungible,
      'spot_pool' as type,
      last_seen as last_updated
  from per_pool
)

select * from final_tags


