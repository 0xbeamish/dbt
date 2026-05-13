{{ config(materialized="table", snowflake_warehouse=var('provenance_warehouse', 'NEXTGEN_PROVENANCE_MEDIUM')) }}

-- Distinct end-user wallet addresses that have ever held/moved a tracked
-- Provenance marker (today: YLDS). Derived from the credits/debits ledger
-- so any address that has appeared as receiver or spender shows up here.
--
-- Provenance address shapes:
--   * Real user wallets   -- short-form bech32, "pb1" + 38 chars total length
--   * Module accounts     -- long-form bech32 from SHA256 module hashes,
--                            "pb1" + 64 chars total length (e.g. marker
--                            module escrow, exchange-module hold pool)
--
-- Filter LENGTH(address) < 50 keeps only short-form wallet addresses and
-- excludes the cosmos module accounts (escrow, hold pools, etc.) that
-- aren't real holders. Cleaner than maintaining an explicit deny list.
--
-- Consumed by the EOA branch of p2p_stablecoin_transfers and the
-- is_wallet calc inside stablecoin_metrics_automatic_labels.
select distinct address, 'eoa' as address_type
from (
    select address from {{ ref('fact_provenance_address_credits') }}
    union
    select address from {{ ref('fact_provenance_address_debits') }}
)
where address is not null
  and length(address) < 50
