# Unification Layer Refactor Guide

## Purpose
- Document the workflow for migrating legacy chain pipelines into the unified Artemis layer.
- Track source-specific nuances so engineers can reproduce the pattern quickly when onboarding additional chains.
- Capture migration status for each provider group and highlight any open follow-ups.

## Unified Pipeline Flow
- `fact_<chain>_events` → standardizes raw log schemas (provider-specific macro) and dedupes.
- `fact_<chain>_decoded_events` → enriches events with `dim_events_silver` and Snowflake decoding UDFs.
- `fact_<chain>_token_transfers` → filters ERC20 transfers from decoded events, attaches token metadata, and prices via Coingecko.
- `fact_<chain>_native_token_transfers` → derives native asset flows from traces + transactions and backfills gas fees. When using Flipside macros, verify `clean_flipside_evm_native_token_transfers` points at the correct `<CHAIN>_FLIPSIDE` sources (traces, transactions, blocks) and extend it if the chain is missing.
- `fact_<chain>_transfers` → unions native and ERC20 transfers into a canonical ledger.
- `fact_<chain>_address_credits` / `fact_<chain>_address_debits` → converts transfer rows into inflow/outflow records.
- `fact_<chain>_address_balances` → windows the net flows to maintain running balances per address + contract.
- Supporting dimensional tables (`dim_<chain>_contract_addresses`, `dim_chain_id_mapping`, Coingecko refs) must be populated for the macros to succeed. Use `dim_chain_id_mapping` (or the seed `seeds/chain_agnostic_ids.csv`) to look up the `chain_agnostic_id` passed into `transfers()` and native transfer macros.

## Flipside-Sourced Chains (e.g., Base, BSC)

### Reference Implementation: Base
- Raw inputs: `base_flipside.core.fact_event_logs`, `fact_transactions`, `fact_traces`.
- Events: `fact_base_events` uses `clean_flipside_evm_events('base')`. Note: Base includes a 5-day incremental predicate as an optimization, but this is not required during initial migration—add incremental predicates later if needed to throttle refresh windows.
- Decoded events: `fact_base_decoded_events` calls `decode_artemis_events('base')`.
- Token transfers: `fact_base_token_transfers` leverages `token_transfer_events('base')`.
- Native transfers: `fact_base_native_token_transfers` uses `clean_flipside_evm_native_token_transfers('base')`.
- Transfers union: `fact_base_transfers` now combines native + ERC20 flows via `transfers('base', '8453')` (chain agnostic id from `dim_chain_id_mapping` or `seeds/chain_agnostic_ids.csv`; always check before wiring up the macro).
- Address flows/balances still rely on legacy `_by_token` models until the remainder of the migration is completed.

### General Migration Checklist Template

Use this checklist as a template when migrating any chain to the unified layer:

1. **Source Validation**
   - Verify `models/__global__sources.yml` includes all required source tables for the chain (e.g., for Flipside: `fact_event_logs`, `fact_transactions`, `fact_traces`, `fact_blocks`). Add any missing tables before compiling models.
   - For Flipside chains: Ensure the macro source switches (in `clean_flipside_evm_events`, `clean_flipside_evm_native_token_transfers`) include your chain name and route to the correct `<CHAIN>_FLIPSIDE` sources.

2. **Events & Decoded Events**
   - Create `fact_<chain>_events` using the appropriate provider macro (e.g., `clean_flipside_evm_events('<chain>')` for Flipside).
   - Create `fact_<chain>_decoded_events` using `decode_artemis_events('<chain>')`.
   - Incremental predicates are optional optimizations—add them later if needed to throttle refresh windows.

3. **Token Transfers**
   - Create `fact_<chain>_token_transfers` using `token_transfer_events('<chain>')` macro with incremental materialization.
   - Confirm downstream models will reference this table instead of legacy `fact_<chain>_address_*_by_token` models.

4. **Native Token Transfers**
   - Create `fact_<chain>_native_token_transfers` using the appropriate provider macro (e.g., `clean_flipside_evm_native_token_transfers('<chain>', '<coingecko_id>')`).
   - Always confirm the native token Coingecko identifier for the chain you're migrating (e.g., `'binancecoin'` for BSC, `'ethereum'` for Ethereum).
   - For Flipside chains: Verify the macro routes to `<CHAIN>_FLIPSIDE.fact_traces`, `fact_transactions`, and `fact_blocks`; extend the source switches if your chain is missing.

5. **Address Flows**
   - Create `fact_<chain>_address_credits` using `evm_address_credits('<chain>')` macro.
   - Create `fact_<chain>_address_debits` using `evm_address_debits('<chain>')` macro.
   - These depend on both token and native transfer models; validate that source data covers required columns (e.g., `value_precise_raw` for Flipside traces).

6. **Address Balances**
   - Create `fact_<chain>_address_balances` using `evm_address_balances('<chain>')` macro.
   - Include the address-prefix incremental predicate for performance: `incremental_predicates = ["DBT_INTERNAL_DEST.address_prefix = DBT_INTERNAL_SOURCE.address_prefix"]`.

7. **Transfers Union**
   - Create `fact_<chain>_transfers` using the shared `transfers('<chain>', '<chain_agnostic_id>')` macro.
   - Look up the `chain_agnostic_id` in `seeds/chain_agnostic_ids.csv` or `dim_chain_id_mapping` (e.g., `'56'` for BSC, `'8453'` for Base). Always verify the value before wiring up the macro.

8. **Contract Discovery & Metadata**
   - Verify `dim_<chain>_contract_addresses` exists and uses `distinct_contract_addresses('<chain>')` macro (typically already set up).
   - Verify `dim_chain_id_mapping` references `chain_agnostic_ids` seed and includes your chain's `chain_agnostic_id` (check `seeds/chain_agnostic_ids.csv`).

9. **Testing & Decommissioning** *(optional/follow-up)*
   - Add model tests (unique + not null on keys, referential integrity) analogous to existing unified chains for production readiness.
   - Deprecate legacy fact models after data validation and rename exposures/workflows accordingly.
   - Consider adding incremental predicates to events/decoded models if you need to throttle refresh windows (not required during initial migration).

## Dune-Sourced Chains (Placeholder)
- Capture equivalent migration checklist referencing a Dune-backed chain (e.g., Polygon) once work begins.
- Document macros such as `clean_dune_evm_native_token_transfers` and any schema quirks (timestamp precision, status flags).

## Goldsky-Sourced Chains (Placeholder)
- Reference Plasma/Linea/Hyperevm migrations that already use `clean_goldsky_*` macros.
- Outline differences vs. Flipside (e.g., incremental windows, realtime flags) and note any pricing fallbacks.

## Next Steps
- Populate the Dune and Goldsky sections with concrete guidance during their respective migrations.
- Update this guide whenever a migration step completes to keep the checklist accurate.
- `seeds/chain_agnostic_ids.csv` enumerates canonical chain IDs (e.g., `eip155:56` for BSC, `eip155:9745` for Plasma). `dim_chain_id_mapping` references the same seed. Verify the value there before calling `transfers()` or configuring native transfer macros.
