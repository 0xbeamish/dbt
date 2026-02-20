# Transactions Pipeline Final Audit Report

**Date:** 2026-02-11
**Branch:** `akhil/arbitrum-nextgendbt`
**Scope:** All 18 chains across 3 providers (Flipside, Goldsky, Dune) — RAW, Bronze, Silver, Gold
**Auditors:** flipside-auditor, goldsky-auditor, dune-auditor (Sonnet agents)
**Coordinator:** team-lead (Opus)

---

## Executive Summary

The transactions pipeline across all 18 chains is **clean and consistent**. No P0 (silent data corruption) or P1 (data loss risk) issues found. All SQL logic is correct. The Gold 24-column slim schema is identical across all providers and UNION ALL-ready.

**Total issues: 0 P0, 0 P1, 0 P2, 1 P3, 4 P4**

The only actionable findings are stale schema.yml documentation files that don't match current SQL output.

---

## P0 Findings (Silent Data Corruption)

**None.**

---

## P1 Findings (Data Loss Risk)

**None.**

---

## P2 Findings (Cross-Provider Consistency)

**None.** All 30 universal Bronze columns are UNION ALL-ready across providers. Gold 24-col schema is identical.

---

## P3 Findings (Code Quality)

### P3-1: Kaia tx_type mapping lacks short-form names

**File:** `nextgen_dbt/models/chains/evm/kaia/dune/bronze/bronze_kaia_transactions.sql` (lines 89-94)

Kaia Bronze only maps Klaytn-specific type names (`TxTypeLegacyTransaction`, `TxTypeEthereumAccessList`, `TxTypeEthereumDynamicFee`). Monad and Sei additionally handle short-form names (`Legacy`, `AccessList`, `DynamicFee`, `Blob`).

**Risk:** Low. Kaia uses Klaytn-specific names, so the short forms are unlikely to appear. But if Kaia's upstream Dune data ever switches to short-form names, tx_type would fall through to `try_cast(rt.type as number)` and return NULL for known types.

**Suggested fix:** Add the short-form cases to Kaia's mapping for defensive consistency.

---

## P4 Findings (Documentation / Stale Schema)

### P4-1: All 6 Flipside Gold schema.yml files document old wide schema (~40 cols) instead of 24-col slim

**Files:**
- `nextgen_dbt/models/chains/evm/arbitrum/flipside/gold/schema.yml`
- `nextgen_dbt/models/chains/evm/avalanche/flipside/gold/schema.yml`
- `nextgen_dbt/models/chains/evm/bsc/flipside/gold/schema.yml`
- `nextgen_dbt/models/chains/evm/ethereum/flipside/gold/schema.yml`
- `nextgen_dbt/models/chains/evm/optimism/flipside/gold/schema.yml`
- `nextgen_dbt/models/chains/evm/polygon/flipside/gold/schema.yml`

**Issue:** Schema.yml documents ~40 columns (old pattern) but Gold SQL outputs exactly 24 columns. Extra documented columns include: `value_precise`, `tx_fee_precise`, `nonce`, `cumulative_gas_used`, `gas_limit`, blob fields, signature fields (`y_parity`, `r`, `s`, `v`), `fallback_price`, `l1_transaction_metadata`, `source_system`, `updated_at`, `vm_type`.

**Impact:** Non-breaking. dbt tests may reference non-existent columns. Misleading for consumers reading schema docs.

### P4-2: Dune effective_gas_price description stale in 4 schema.yml files

**Files:**
- `nextgen_dbt/models/chains/evm/monad/dune/bronze/schema.yml`
- `nextgen_dbt/models/chains/evm/kaia/dune/gold/schema.yml` (line 185)
- `nextgen_dbt/models/chains/evm/monad/dune/gold/schema.yml` (line 52)
- `nextgen_dbt/models/chains/evm/sei/dune/gold/schema.yml` (line 188)

**Issue:** Description says "For EIP-1559: max_fee_per_gas if available, otherwise gas_price" — describes old coalesce behavior. SQL now uses `gas_price` directly per the fix in commit `5e2197801`.

### P4-3: Goldsky Bronze schema.yml use old domain names in descriptions

**Files:** Abstract, HyperEVM, Plasma, Tempo, Soneium, Worldchain Bronze schema.yml

**Issue:** `additional_chain_metadata` descriptions reference old domain paths like `l1.receipt_l1_fee` instead of current `l1_settlement_data.l1_fee`. The actual SQL uses correct domain names — this is a description-only cosmetic issue.

### P4-4: HyperEVM RAW missing `merge_exclude_columns` config

**File:** `nextgen_dbt/models/chains/evm/hyperevm/goldsky/raw/raw_hyperevm_transactions.sql` (lines 7-15)

**Issue:** All other 17 RAW files include `merge_exclude_columns=["transaction_hash", "ingested_at"]` in their config. HyperEVM RAW omits this. On merge updates, `ingested_at` could be overwritten (losing original ingestion timestamp). Not a data correctness issue, but inconsistent.

---

## Dune Fix Verification

Both recent bug fixes verified **identical** across all 3 Dune chains (Kaia, Monad, Sei):

| Fix | Kaia | Monad | Sei | Status |
|-----|:----:|:-----:|:---:|--------|
| `converted_values` CTE (hex conversion) | Identical | Identical | Identical | VERIFIED |
| `effective_gas_price = gas_price` (not coalesce) | Confirmed | Confirmed | Confirmed | VERIFIED |
| `tx_fee = gas_used * gas_price` (not coalesce) | Confirmed | Confirmed | Confirmed | VERIFIED |
| Row hash references `gas_price` directly | Confirmed | Confirmed | Confirmed | VERIFIED |

**Minor variance (not a bug):** Kaia `tx_fee` uses `rt.gas_used * rt.gas_price` without `::float` cast (RAW gas_price is `number(38,0)`). Monad/Sei use `rt.gas_used * rt.gas_price::float` (RAW gas_price is `varchar`). Both produce correct results.

---

## Cross-Provider Comparison Matrix

### Gold 24-Column Schema: IDENTICAL across all 18 chains

All 18 Gold models output the same 24 columns in the same order with the same types. UNION ALL ready.

### Bronze Universal Columns (30 shared)

| Column | Flipside | Goldsky | Dune | Type | Compatible |
|--------|:--------:|:-------:|:----:|------|:----------:|
| block_number | Y | Y | Y | number(38,0) | YES |
| block_timestamp | Y | Y | Y | timestamp_ntz(9) | YES |
| block_date | Y | Y | Y | date | YES |
| transaction_hash | Y | Y | Y | varchar | YES |
| from_address | Y | Y | Y | varchar (lowercased) | YES |
| to_address | Y | Y | Y | varchar (lowercased) | YES |
| origin_function_signature | Y | Y | Y | varchar | YES |
| value | Y | Y | Y | float (native token) | YES |
| value_precise_raw | Y | Y | Y | varchar (Wei string) | YES |
| value_precise | Y | Y | Y | varchar (ETH string) | YES |
| tx_fee | Y | Y | Y | float (native token) | YES |
| tx_fee_precise | Y | Y | Y | varchar (Wei string) | YES |
| tx_succeeded | Y | Y | Y | boolean | YES |
| tx_type | Y | Y | Y | number(38,0) | YES |
| nonce | Y | Y | Y | number(38,0) | YES |
| transaction_index | Y | Y | Y | number(38,0) | YES |
| input_data | Y | Y | Y | varchar | YES |
| gas_price | Y | Y | Y | float (Wei) | YES |
| effective_gas_price | Y | Y | Y | float (Wei) | YES |
| gas_used | Y | Y | Y | number(38,0) | YES |
| gas_limit | Y | Y | Y | number(38,0) | YES |
| cumulative_gas_used | Y | Y | Y | number(38,0) | YES |
| max_fee_per_gas | Y | Y | Y | float | YES |
| max_priority_fee_per_gas | Y | Y | Y | float | YES |
| source_unique_id | Y | Y | Y | varchar | YES |
| additional_chain_metadata | Y | Y | Y | variant | YES |
| artemis_chain_id | Y | Y | Y | (from dim) | YES |
| chain | Y | Y | Y | varchar | YES |
| vm_type | Y | Y | Y | varchar | YES |
| source_row_hash | Y | Y | Y | varchar (MD5) | YES |

### Provider-Specific Bronze Columns (9 total)

| Column | Flipside | Goldsky | Dune |
|--------|:--------:|:-------:|:----:|
| y_parity | Y | — | — |
| r | Y | — | — |
| s | Y | — | — |
| v | Y | — | — |
| access_list | Y | — | Y |
| receipt_contract_address | — | Y | — |
| source_system | Y | Y | Y |
| ingested_at | Y | Y | Y |
| updated_at | Y | Y | Y |

### Implementation Differences (same semantic output, different mechanics)

| Aspect | Flipside | Goldsky | Dune |
|--------|----------|---------|------|
| gas_price source | Gwei * 1e9 → Wei | Hex → `goldsky_hex_to_number` (Wei) | Already Wei |
| effective_gas_price | Dedicated source column | `coalesce(receipt_effective_gas_price, gas_price)` | `gas_price` (already effective in Dune) |
| value conversion | Pre-computed by provider | Hex → macro / 1e18 | Hex VALUE_BINARY → `converted_values` CTE / 1e18 |
| timestamp | Direct UTC | Direct UTC | Pacific → UTC via `convert_timezone` |
| cumulative_gas_used | Direct from source | Direct from receipt | Window function `SUM()` |
| origin_function_sig | Direct from source | `substring(input, 1, 10)` | `substring(data_hex, 1, 10)` |
| source_unique_id | `fact_transactions_id` | `id` (Goldsky internal) | `hash_hex` (tx hash) |
| row hash precision | `precision=9` (Gwei origin) | Raw `::varchar` (integer Wei) | `precision=0` (integer Wei) |

---

## Informational Notes (not issues)

### Latent bug in `goldsky_hex_to_number` macro
The macro's hex path uses `try_to_number(value, 16)` where `16` is treated as precision, not base-16 (same bug pattern as the old Dune code). Currently dead code because Goldsky sends decimal strings, not hex. No data impact, but would break if Goldsky ever sends hex-prefixed values. Already documented in `session_context.md`.

### Silver layer status
- **Active Silver models (2):** Ethereum (UNION with genesis), Linea (JOIN with receipts)
- **Disabled Silver models (15):** All others correctly have `enabled=false`
- **No Silver directory (1):** Monad (Dune) — no Silver needed

---

## Clean Bill of Health

The following were checked and found correct across all 18 chains:

- All Bronze column counts match targets (Flipside 38, Goldsky 34, Dune 34, ETH Genesis 26, Linea 27)
- All Gold models output exactly 24 columns in identical order
- All Gold source routing correct (16 from Bronze, 2 from Silver)
- All `l1_fee` unpacking uses `additional_chain_metadata:l1_settlement_data:l1_fee::float`
- All `additional_chain_metadata` uses `object_construct_keep_null`
- All domain names match `session_context.md` definitions
- All `COALESCE` fallbacks are semantically valid
- All incremental logic correct (merge strategy, lookback days, hash-based filter)
- All row hashes include correct mutable fields, exclude immutable fields
- All `normalize_numeric_for_hash` applied appropriately per provider
- All `source_unique_id` values are stable and unique per provider
- No type casting precision loss
- No unit conversion errors
- No timestamp bugs
- No join fan-outs
- No WHERE filters excluding valid data
- No division-by-zero risks
- No hardcoded magic numbers (only source_system strings)
- Dune hex conversion fix (`converted_values` CTE) verified identical across all 3 chains
- Dune effective_gas_price fix (`gas_price` directly) verified identical across all 3 chains
- `receipt_contract_address` present with inline comment in all 8 non-Linea Goldsky Bronze files
