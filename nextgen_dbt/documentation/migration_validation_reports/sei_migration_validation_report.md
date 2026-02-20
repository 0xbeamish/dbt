# Chain Migration Validation Report: Sei (God PR Re-validation)

## Summary
- **PR:** #3079 (`akhil/nextgen-god-branch`)
- **Validation Date:** 2026-02-18
- **Previous Report:** 2026-02-10 (override column pattern — superseded)
- **Provider:** Dune
- **Chain Type:** L1 (chain_id 1329)
- **Reference Chain:** Kaia (Dune L1)
- **Status:** PASS

---

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 0. Orientation | ✅ | Dune L1, 4 fact types, reference: Kaia |
| 1. Legacy Completeness | ✅ | All 4 core models migrated; ~47 staging + ~7 project legacy models — all derivations |
| 2. RAW Layer | ✅ | Clean — no NULL-padding, no LOWER(), no computed columns. VALUE overflow moved to Bronze. |
| 3. Bronze Layer | ✅ | All transformations correct; `additional_chain_metadata` properly used; no stale override columns |
| 4. Silver Layer | ✅ | All 4 models correctly deprecated (enabled=false) |
| 5. Gold Layer | ✅ | 24-column slim transactions, `l1_fee` correctly NULL for L1, all configs correct |
| 6. Schema.yml | ✅ | RAW blocks + traces schema.yml synced to actual SQL columns. Silver phantom columns cosmetic (disabled). |
| 7. Project Config | ✅ | `enabled: true`, all 4 fact_types, database routing configured |
| 8. Cross-Chain | ✅ | Matches Kaia reference perfectly (only difference: Sei lacks `fee_payer` in chain_specific_fees) |

---

## `additional_chain_metadata` Assessment

| Model | Expression | Domains | Correct? |
|-------|-----------|---------|----------|
| Bronze blocks | `null::variant` | None | ✅ L1, no chain-specific block fields |
| Bronze transactions | `object_construct_keep_null(...)` | `chain_specific_fees` | ✅ Contains `priority_fee_per_gas` |
| Bronze events | `null::variant` | None | ✅ No chain-specific event fields |
| Bronze traces | `null::variant` | None | ✅ No chain-specific trace fields |

**Transactions domain detail:**
```sql
object_construct_keep_null(
    'chain_specific_fees', object_construct_keep_null(
        'priority_fee_per_gas', rt.priority_fee_per_gas
    )
)
```

Compared to Kaia reference which has both `fee_payer` and `priority_fee_per_gas` — Sei correctly only packs `priority_fee_per_gas` (no delegated fee mechanism on Sei).

**Hash exclusion verified:** `additional_chain_metadata` VARIANT is NOT in any `source_row_hash` computation. Underlying source fields (`priority_fee_per_gas`) are hashed directly. ✅

---

## Silver Layer Status

All 4 Silver models deprecated (`enabled: false`). Correct for Dune provider — Dune provides `TX_FROM_HEX`/`TX_TO_HEX` directly in logs and traces, eliminating the need for Silver JOIN enrichment.

---

## Gold Layer Configuration

| Config | blocks | transactions | events | traces |
|--------|--------|-------------|--------|--------|
| materialized | incremental ✅ | incremental ✅ | incremental ✅ | incremental ✅ |
| incremental_strategy | merge ✅ | merge ✅ | merge ✅ | merge ✅ |
| cluster_by | block_date ✅ | block_date ✅ | block_date ✅ | block_date ✅ |
| warehouse | NEXTGEN_SEI_SMALL ✅ | NEXTGEN_SEI_SMALL ✅ | NEXTGEN_SEI_SMALL ✅ | NEXTGEN_SEI_SMALL ✅ |
| pre_hook | dynamic_warehouse ✅ | dynamic_warehouse ✅ | dynamic_warehouse ✅ | dynamic_warehouse ✅ |

**Gold transactions 24-column schema:** ✅ Matches exactly.

**`l1_fee` extraction:** `additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee` — returns NULL for Sei (L1 chain). ✅

---

## Issues

### ~~P2 (Doc) — RAW blocks schema.yml massive drift~~ **Fixed.**

Had ~14 phantom columns (Gold NULL-padded columns at RAW level) + ~13 undocumented columns. Synced to actual 25-column RAW SQL output.

### ~~P2 (Doc) — RAW traces schema.yml naming drift~~ **Fixed.**

Used lowercase Bronze names instead of uppercase Dune RAW names. Listed `origin_from_address`/`origin_to_address` instead of actual column names. Synced to actual 37-column RAW SQL output.

### P2 (Doc) — Silver schema.yml phantom columns

Silver transactions lists ~11 phantom columns not in Bronze: `blob_versioned_hashes`, `max_fee_per_blob_gas`, `blob_gas_used`, `blob_gas_price`, `y_parity`, `authorization_list`, `r`, `s`, `v`, `fallback_price`, `blob_versioned_hashes`. Silver events lists `origin_from_address`/`origin_to_address` instead of `tx_from_address`/`tx_to_address`. All cosmetic since Silver is disabled.

### ~~P2 (Info) — VALUE overflow handling in RAW traces~~ **Fixed.**

Moved `CASE WHEN VALUE > 1e38 THEN NULL` from RAW to Bronze. RAW now uses `VALUE::float` (pure type casting matching Dune source type). Bronze applies the overflow guard during Wei→native token conversion.

### P2 (Info) — Sei-specific `chain_specific_fees` domain

Only `priority_fee_per_gas` packed (simpler than Kaia which also has `fee_payer` for delegated fee mechanism). Correct — Sei has no delegated fee mechanism.

### P2 (Info) — Cosmos/IBC models out of scope

7 legacy staging models handle non-EVM Cosmos/IBC data:
- `fact_sei_cosmos_token_transfers.sql`
- `fact_sei_ibc_transfer_packets.sql`
- `fact_sei_ibc_transfers_in.sql` / `_out.sql`
- `fact_sei_message_events.sql`
- `fact_sei_wasm_decoded_transfers.sql`
- `fact_sei_token_transfers.sql` (partial Cosmos)

Not applicable to EVM migration pipeline.

---

## Legacy Model Assessment — Data Gap vs Derivation

### Source Tracing Summary

| Category | Count | Ultimate Source | Data Gap? | Nextgen Placement |
|----------|-------|----------------|-----------|-------------------|
| Stablecoin transfers/metrics | 7 | Dune `logs` → decoded Transfer events | No | Decoded events layer |
| Token transfers | 2 | Dune `logs` → decoded Transfer events | No | Decoded events layer |
| Native transfers | 1 | Dune `traces` + `transactions` | No | Trace-derived layer |
| Decoded events | 1 | Dune `logs` + ABI reference tables | No | Decoded events layer |
| DEX volumes | 1 | `DUNE_DEX_VOLUMES.trades` (external) | No | Analytics layer |
| DAA/txns/gas/revenue | 1 | Dune `transactions` + prices | No | Metrics layer |
| User tracking (DAU, new, rolling) | 5 | Dune `transactions` | No | Analytics/metrics layer |
| Supply/emissions | 2 | External sources + prices | No | Seed + metrics layer |
| Balance/debit/credit | 6 | Dune `traces` + `logs` | No | Trace-derived + decoded events |
| Contracts/dimensions | 3 | Dune `traces` + hardcoded | No | Seed CSVs |
| EVM-specific wrappers | 5 | Dune `transactions`/`logs`/`traces` | No | Analytics layer |
| Cosmos/IBC | 7 | Non-EVM sources | N/A | Out of scope |
| Projects (metrics/retention) | 7 | Derivations of above | No | Metrics layer |

**No true data gaps.** All ~47 staging + ~7 project legacy models are derivations of data already in Gold (events, traces, transactions). No genesis tack-ins needed. Dune also provides `logs_decoded` table for future decoded events integration.

**Dependency chain for metrics parity:** Gold → decoded events (bottleneck) → transfers/DEX/revenue → metrics layer.

---

## Cross-Chain Comparison (vs Kaia)

| Model | Match? | Differences |
|-------|--------|-------------|
| RAW blocks | ✅ | Identical column set |
| RAW transactions | ✅ | Kaia has FEE_PAYER/FEE_PAYER_HEX (Kaia-specific delegation) |
| RAW events | ✅ | Identical |
| RAW traces | ✅ | Sei has VALUE overflow handling; TRACE_ADDRESS uses VARIANT→VARCHAR cast |
| Bronze blocks | ✅ | Identical |
| Bronze transactions | ✅ | Kaia `chain_specific_fees` has `fee_payer` + `priority_fee_per_gas`; Sei has only `priority_fee_per_gas` |
| Bronze events | ✅ | Identical |
| Bronze traces | ✅ | Identical |
| Gold blocks | ✅ | Identical |
| Gold transactions | ✅ | Identical 24-column schema |
| Gold events | ✅ | Identical |
| Gold traces | ✅ | Identical |

---

## Protocol Contracts & Seeds

**Chain seed:** ✅ `sei,evm,eip155,1329,...,layer-1,...,sei-network`

**Protocol contracts (4):**

| Protocol | Address | Type | Symbol | Verified |
|----------|---------|------|--------|----------|
| circle | 0xe15f...2392 | token/erc20/stablecoin | USDC (6 dec) | ✅ |
| tether | 0x9151...ecc5 | token/erc20/stablecoin | USDT (6 dec) | ✅ |
| usda | 0xff12...9acc | token/erc20/stablecoin | USDa (18 dec) | ✅ |
| unknown | 0x1414...6d38 | treasury | USDa treasury | ✅ |

All `protocol_code`s verified in `protocols_seed.csv`: circle ✅, tether ✅, usda ✅, unknown ✅

---

## Conclusion

Sei migration is clean. No P0 or P1 issues. The only actionable items are schema.yml documentation drift (P2 Doc), which is cosmetic and does not affect pipeline execution or data correctness. The VALUE overflow in RAW traces is technically a medallion violation but functionally benign (1 row, failed trace).

**Previous critical issues (from old report) — all resolved in current architecture:**
- ~~Missing override columns on events~~ → Replaced by `additional_chain_metadata` pattern (no override columns needed)
- ~~Missing Sei in dbt_project.yml chains section~~ → Present and correctly configured
- ~~Missing `enabled: true` in evm_chains~~ → Present
