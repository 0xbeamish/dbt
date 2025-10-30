{{
    config(
        materialized="table",
        snowflake_warehouse="RAYDIUM"
    )
}}

-- Extract Raydium CPMM Initialize events and emit two vault tag rows per pool
-- Output schema: address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated

with init as (
  select
      t.block_timestamp,
      t.tx_id,
      t.decoded_accounts
  from {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }} t
  where t.program_id = 'CPMMoo8L3F4NbTegBCKVNunggL7H1ZpdTHKxQB5qKP1C' -- RAYDIUM_CPMM
    and t.succeeded = true
    and lower(t.event_type) = 'initialize'
),

f as (
  select
      i.block_timestamp,
      i.tx_id,
      max(iff(lower(a.value:name::string) = 'poolstate',   a.value:pubkey::string, null)) as pool_id,
      max(iff(lower(a.value:name::string) = 'token0mint',  a.value:pubkey::string, null)) as token0_mint,
      max(iff(lower(a.value:name::string) = 'token1mint',  a.value:pubkey::string, null)) as token1_mint,
      max(iff(lower(a.value:name::string) = 'token0vault', a.value:pubkey::string, null)) as token0_vault,
      max(iff(lower(a.value:name::string) = 'token1vault', a.value:pubkey::string, null)) as token1_vault,
      max(iff(lower(a.value:name::string) = 'authority',   a.value:pubkey::string, null)) as authority
  from init i,
       lateral flatten(input => i.decoded_accounts) a
  group by 1,2
),

per_pool as (
  select
      pool_id,
      any_value(token0_mint)  as token0_mint,
      any_value(token1_mint)  as token1_mint,
      any_value(token0_vault) as token0_vault,
      any_value(token1_vault) as token1_vault,
      any_value(authority)    as authority,
      min(block_timestamp)    as first_seen,
      max(block_timestamp)    as last_seen
  from f
  where pool_id is not null
    and token0_vault is not null
    and token1_vault is not null
  group by pool_id
),

final_tags as (
  select
      token0_vault as address,
      'Raydium CPMM Vault: ' || substr(token0_mint,1,6) || '-' || substr(token1_mint,1,6) || ' (0)' as name,
      'raydium' as artemis_application_id,
      'solana' as chain,
      null as is_token,
      null as is_fungible,
      'spot_pool' as type,
      last_seen as last_updated
  from per_pool
  union all
  select
      token1_vault as address,
      'Raydium CPMM Vault: ' || substr(token0_mint,1,6) || '-' || substr(token1_mint,1,6) || ' (1)' as name,
      'raydium' as artemis_application_id,
      'solana' as chain,
      null as is_token,
      null as is_fungible,
      'spot_pool' as type,
      last_seen as last_updated
  from per_pool
)

select * from final_tags


