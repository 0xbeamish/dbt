-- depends_on: {{ ref('fact_movevm_transfer_legs') }}

{% set lookback_days = get_lookback_days() %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{{ config(
    alias="fact_token_transfers",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_chain_date_pred_filter(lookback_days, fully_backfill_chains, only_run_chains)],
    snowflake_warehouse='NEXTGEN_MOVEVM_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_MOVEVM_LARGE', 'NEXTGEN_MOVEVM_2XL')],
    post_hook=["{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}"],
    full_refresh=var("allow_full_refresh_movevm_token_transfers", false),
    database="GOLD",
    schema="MOVEVM",
    tags=["movevm_facts"],
    group="movevm_core"
) }}

{# GOLD.MOVEVM: Cross-chain MoveVM token transfers (paired).

   Mirrors the EVM split: chains/movevm/_all/fact_movevm_transfer_legs is the
   leg-level substrate (one row per Withdraw/Deposit leg, unioned across chains
   via movevm_chains_config()), and this core model reconstructs paired
   transfers via the shared build_movevm_leg_pair_reconstruction macro. Sui
   adds itself to movevm_chains_config() and the macro pairs Sui transfers
   automatically — no Sui-specific reconstruction logic needed.

   Output cardinality (per (chain, block_date)):
     - one row per paired transfer (transfer_category='transfer')
     - one row per lone DepositEvent (transfer_category='mint')
     - one row per lone WithdrawEvent (transfer_category='burn')

   ADDRESS CASE: Macro preserves source casing (lowercased at Bronze for
   MoveVM hex). Stablecoin views apply lower() defensively at join boundaries. #}

with transfer_pairs as (
    {{ build_movevm_leg_pair_reconstruction(
        ref('fact_movevm_transfer_legs'),
        lookback_days=lookback_days
    ) }}
),

remapped as (
    select
        block_number,
        block_timestamp,
        block_date,
        transaction_hash,
        event_index,
        from_address,
        to_address,
        token_address as contract_address,
        amount,
        amount_raw,
        transfer_category,
        additional_chain_metadata,
        artemis_chain_id,
        chain,
        vm_type,
        source_system,
        ingested_at,
        source_row_hash
    from transfer_pairs
)

select
    {{ gold_columns('movevm', 'token_transfers') }}
from remapped
-- Companion to the bronze_aptos_transfer_legs final-SELECT guard (#4692,
-- mirrors #4682). A reconstructed transfer with NULL contract_address is
-- unrouteable — no token it is a transfer of — and trips the bare
-- (unscoped) not_null test on contract_address, then propagates into
-- NULL-keyed fact_movevm_address_balances rows. contract_address here is
-- token_address carried up through build_movevm_leg_pair_reconstruction;
-- a NULL-token leg yields a NULL-contract pair.
--
-- SCOPED TO contract_address ONLY — deliberately NOT from_address /
-- to_address: the leg-pair macro emits NULL from_address on lone mints
-- and NULL to_address on lone burns BY DESIGN. Those NULLs are valid
-- (transfer_category 'mint'/'burn' gates them downstream); filtering
-- them would silently drop legitimate mint/burn supply rows.
--
-- NOT retroactive: incremental (delete+insert, lookback). Pre-existing
-- NULL-contract rows on the historical dates persist until the same
-- scoped backfill that clears the upstream bronze_aptos_transfer_legs
-- legs (#4692 PR body) reprocesses these partitions.
where contract_address is not null
