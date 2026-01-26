{{ config(
    materialized="table",
    snowflake_warehouse="MEDIUM"
) }}

/*
Tulip Protocol Address Labeling

Tracks TVL for Tulip Protocol's auto-compounding Vaults product on Solana.

IMPORTANT METHODOLOGY NOTES:
- This tracks ONLY the Vaults product (auto-compounding LP tokens)
- Does NOT include Tulip Lending (to avoid double-counting with Solend)
- Does NOT include Leveraged Farming (different program, address unknown)

Address Tracked:
- 8gEGZbUfVE1poBq71VHKX9LU7ca4x8wTUyZgcbyQe51s: Tulip Vaults Program
  All token accounts owned by this address represent user deposits in Tulip vaults

TVL Double-Counting Context:
Tulip's lending product deposits user funds into Solend pools. Since we already
track Solend TVL separately (fact_solend_lending_pool_balances), including
Tulip lending deposits here would double-count those assets. Following DeFiLlama's
post-2022 methodology, we only count assets at the direct user interaction point.
*/

select distinct
    account_address as address,
    'Tulip Protocol Vault' as name,
    'tulip' as artemis_application_id,
    'solana' as chain,
    false as is_token,
    null as is_fungible,
    'pool' as type,
    sysdate() as last_updated
from {{ source('solana_flipside', 'fact_token_account_owners') }}
where owner = '8gEGZbUfVE1poBq71VHKX9LU7ca4x8wTUyZgcbyQe51s'
