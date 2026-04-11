{{ config(
    alias="eoa_addresses",
    materialized="incremental",
    unique_key=["chain", "address"],
    incremental_strategy="merge",
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_XL')],
    post_hook=["{{ set_clustering_key(['chain', 'address']) }}"],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    enabled=true,
    database="GOLD",
    schema="EVM",
    group="evm_core"
) }}

-- GOLD.EVM: Unified EOA (Externally Owned Account) addresses across all EVM chains
--
-- An address is an EOA if it has ever initiated a transaction (from_address).
-- On EVM, only EOAs can initiate transactions — contracts cannot.
--
-- Append-only: once an address is an EOA, it's an EOA forever. No updates or deletes.
-- Incremental runs only insert net-new addresses from the lookback window.
--
-- Used downstream for is_wallet derivation in stablecoin P2P metrics.

select distinct
    chain,
    artemis_chain_id,
    from_address as address
from {{ ref("fact_evm_transactions") }} fact_evm_transactions
{% if is_incremental() %}
    where block_date >= dateadd(day, -{{ get_lookback_days() or 3 }}, sysdate()::date)
      and not exists (
          select 1 from {{ this }} t
          where t.chain = fact_evm_transactions.chain
            and t.address = fact_evm_transactions.from_address
      )
{% endif %}
