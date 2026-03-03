{{
    config(
        materialized="incremental",
        unique_key="address",
        snowflake_warehouse="ORCA"
    )
}}

-- Emits one row per token vault belonging to an Orca pool (Whirlpool CLMM + legacy V1/V2)
-- Must conform to dim_global_labeled_addresses required columns:
-- address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated
--
-- Programs tracked:
--   Whirlpool CLMM: whirLbMiicVdio4qvUfM5KAg6Ct8VwpYzGff3uctyCc (vault accounts: tokenVaultA/tokenVaultB)
--   Orca Swap V1:   DjVE6JNiYqPL2QXyCUUh8rNjHrbz9hXHNYt99MQ59qw1 (vault accounts: tokenA/tokenB)
--   Orca Swap V2:   9W959DqEETiGZocYWCQPaJ6sBmUzgfxXfqGeTEdp3aQP (vault accounts: tokenA/tokenB)

with src as (
  select
      block_timestamp,
      tx_id,
      program_id,
      event_type,
      decoded_accounts
  from {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }}
  where program_id in (
      'whirLbMiicVdio4qvUfM5KAg6Ct8VwpYzGff3uctyCc',
      'DjVE6JNiYqPL2QXyCUUh8rNjHrbz9hXHNYt99MQ59qw1',
      '9W959DqEETiGZocYWCQPaJ6sBmUzgfxXfqGeTEdp3aQP'
  )
    and (
        (program_id = 'whirLbMiicVdio4qvUfM5KAg6Ct8VwpYzGff3uctyCc'
         and lower(event_type) like '%initialize%pool%')
        or (program_id in (
            'DjVE6JNiYqPL2QXyCUUh8rNjHrbz9hXHNYt99MQ59qw1',
            '9W959DqEETiGZocYWCQPaJ6sBmUzgfxXfqGeTEdp3aQP')
         and lower(event_type) like '%initialize%')
    )
    {% if is_incremental() %}
        and block_timestamp >= (select dateadd('day', -3, max(last_updated)) from {{ this }})
    {% endif %}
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

vaults as (
  select
      f.program_id,
      f.pubkey as vault_account,
      f.block_timestamp as last_seen
  from flat f
  where
      (
          f.program_id = 'whirLbMiicVdio4qvUfM5KAg6Ct8VwpYzGff3uctyCc'
          and f.account_name in ('tokenvaulta', 'tokenvaultb')
      )
      or
      (
          f.program_id in (
              'DjVE6JNiYqPL2QXyCUUh8rNjHrbz9hXHNYt99MQ59qw1',
              '9W959DqEETiGZocYWCQPaJ6sBmUzgfxXfqGeTEdp3aQP'
          )
          and f.account_name in ('tokena', 'tokenb')
      )
)

select distinct
    vault_account                              as address,
    case
        when program_id = 'whirLbMiicVdio4qvUfM5KAg6Ct8VwpYzGff3uctyCc'
            then 'Orca Whirlpool token vault'
        else 'Orca Legacy token vault'
    end                                        as name,
    'orca'                                     as artemis_application_id,
    'solana'                                   as chain,
    null                                       as is_token,
    null                                       as is_fungible,
    'spot_pool'                                as type,
    coalesce(max(last_seen) over (), '2025-06-17 16:00:00'::timestamp_ntz) as last_updated
from vaults
