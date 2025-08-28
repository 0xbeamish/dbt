{{
    config(
        materialized="table",
        snowflake_warehouse="ANALYTICS_XL"
    )
}}

-- MarginFi v2 bank vault SPL token accounts (supply-side TVL)

with raw as (
  select
      e.block_timestamp,
      lower(f.value:name::string)    as account_name,
      lower(f.value:pubkey::string)  as address
  from solana_flipside.core.ez_events_decoded e,
       -- If decoded_accounts exists, use it; otherwise fall back to decoded_instruction.accounts
       lateral flatten(
         input => coalesce(e.decoded_accounts, parse_json(e.decoded_instruction):accounts)
       ) f
  where e.program_id = 'MFv2hWf31Z9kbCa1snEPYctwafyhdvnV7FZnsebVacA' -- marginfi v2
    -- vault account names per docs (bank_liquidity_vault + emissions)
    and regexp_like(lower(f.value:name::string), '(bank_)?(liquidity|emissions).*vault$')
),

-- keep only real SPL token accounts (avoid authorities, non-token accounts)
vaults as (
  select
      r.address,
      max(r.block_timestamp) as last_updated
  from raw r
  join {{ ref('fact_solana_token_account_to_mint') }} t
    on lower(t.account_address) = r.address
  group by 1
)

select
  address,
  'MarginFi v2 Bank Liquidity/Emissions Vault' as name,
  'marginfi' as artemis_application_id,
  'solana' as chain,
  null as is_token,
  null as is_fungible,
  'lending_pool' as type,
  last_updated
from vaults
