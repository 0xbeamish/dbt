{{
    config(
        materialized="table",
        snowflake_warehouse="ORCA"
    )
}}

-- Emits one row per token vault belonging to an Orca Whirlpool
-- Must conform to dim_global_labeled_addresses required columns:
-- address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated

with src as (
  select
      block_timestamp,
      tx_id,
      program_id,
      event_type,
      decoded_accounts
  from {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }}
  where program_id = 'whirLbMiicVdio4qvUfM5KAg6Ct8VwpYzGff3uctyCc'
    and lower(event_type) like '%initialize%pool%'
),

flat as (
  select
      s.block_timestamp,
      s.tx_id,
      s.program_id,
      lower(f.value:name)            as account_name,
      cast(f.value:pubkey as string) as pubkey
  from src s,
  lateral flatten(input => s.decoded_accounts) f
),

pool_per_tx as (
  select
      program_id,
      tx_id,
      max(block_timestamp) as last_seen,
      max(iff(account_name = 'whirlpool', pubkey, null)) as whirlpool
  from flat
  group by 1,2
),

vaults as (
  select
      p.whirlpool,
      p.program_id,
      case
        when f.account_name = 'tokenvaulta' then 'token_vault_a'
        when f.account_name = 'tokenvaultb' then 'token_vault_b'
      end as vault_role,
      f.pubkey as vault_account,
      p.last_seen
  from flat f
  join pool_per_tx p
    using (program_id, tx_id)
  where f.account_name in ('tokenvaulta','tokenvaultb')
)

select distinct
    vault_account                              as address,
    'Orca Whirlpool token vault'               as name,
    'orca'                                     as artemis_application_id,
    'solana'                                   as chain,
    null                                       as is_token,
    null                                       as is_fungible,
    'spot_pool'                                as type,
    coalesce(max(last_seen) over (), '2025-06-17 16:00:00'::timestamp_ntz) as last_updated
from vaults


