{{
    config(
        materialized="table",
        snowflake_warehouse="RAYDIUM"
    )
}}

-- Extract Raydium AMM v4 pool initialization events and emit two vault tag rows per pool
-- Output schema: address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated

with init as (
  select
      t.block_timestamp,
      t.tx_id,
      t.decoded_accounts
  from {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }} t
  where t.program_id = '675kPX9MHTjS2zt1qfr1NYHuzeLXfQM9H24wFSUt1Mp8' -- RAYDIUM_AMM_V4
    and t.succeeded = true
    and lower(t.event_type) in ('initialize2','initialize')
),

f as (
  select
      i.block_timestamp,
      i.tx_id,
      max(iff(lower(a.value:name::string) in ('amm','poolstate','pool_state'), a.value:pubkey::string, null)) as pool_id,
      max(iff(lower(a.value:name::string) in ('coinmint','basemint'), a.value:pubkey::string, null)) as coin_mint,
      max(iff(lower(a.value:name::string) in ('pcmint','quotemint'), a.value:pubkey::string, null)) as pc_mint,
      max(iff(lower(a.value:name::string) in ('poolcointokenaccount','basevault','coinvault'), a.value:pubkey::string, null)) as coin_vault,
      max(iff(lower(a.value:name::string) in ('poolpctokenaccount','quotevault','pcvault'), a.value:pubkey::string, null)) as pc_vault
  from init i,
       lateral flatten(input => i.decoded_accounts) a
  group by 1,2
),

per_pool as (
  select
      pool_id,
      any_value(coin_mint) as coin_mint,
      any_value(pc_mint)   as pc_mint,
      any_value(coin_vault) as coin_vault,
      any_value(pc_vault)   as pc_vault,
      min(block_timestamp)  as first_seen,
      max(block_timestamp)  as last_seen
  from f
  where pool_id is not null
    and coin_vault is not null
    and pc_vault   is not null
  group by pool_id
),

final_tags as (
  select
      coin_vault as address,
      'Raydium AMM v4 Vault: ' || substr(coin_mint,1,6) || '-' || substr(pc_mint,1,6) || ' (coin)' as name,
      'raydium' as artemis_application_id,
      'solana' as chain,
      null as is_token,
      null as is_fungible,
      'spot_pool' as type,
      last_seen as last_updated
  from per_pool
  union all
  select
      pc_vault as address,
      'Raydium AMM v4 Vault: ' || substr(coin_mint,1,6) || '-' || substr(pc_mint,1,6) || ' (pc)' as name,
      'raydium' as artemis_application_id,
      'solana' as chain,
      null as is_token,
      null as is_fungible,
      'spot_pool' as type,
      last_seen as last_updated
  from per_pool
)

select * from final_tags


