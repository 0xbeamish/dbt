# Kaia — NextGen Migration Validation Report

**Chain:** Kaia (L1, formerly Klaytn — PoL consensus)
**Provider:** Dune
**PR:** #3079 (`akhil/nextgen-god-branch`)
**Validated:** 2026-02-18
**Status:** PASS

---

## Phase Results

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 0 | Orientation | PASS | Dune L1, 4 layers (RAW/Bronze/Silver/Gold), all 4 fact types, Silver deprecated for all |
| 1 | Legacy Completeness & Data Gaps | PASS | 4 core models migrated; ~10+ specialty models traced (fees, supply, foundation, stablecoins) — all derivations, no true data gaps |
| 2 | RAW Layer | PASS | No forbidden patterns (no `null::`, `lower()`, `md5`, `concat_ws`) |
| 3 | Bronze Layer | PASS | `additional_chain_metadata` correctly packs `chain_specific_fees` on transactions (Kaia delegated fee mechanism); `null` on blocks/events/traces |
| 4 | Silver Layer | PASS | All 4 deprecated (`enabled=false`, stub SQL) — Dune provides tx addresses in logs/traces, no enrichment needed |
| 5 | Gold Layer | PASS | 24-column transactions, correct `l1_fee` extraction (NULL for L1), 41-column blocks with default builder values |
| 6 | Schema.yml | PASS (P2 docs) | Silver schema.yml has phantom columns for disabled models |
| 7 | Project Config | PASS | Enabled, all 4 fact types, seeds correct |
| 8 | Cross-Chain | N/A | Kaia IS the Dune reference — other Dune chains compare to this |

---

## `additional_chain_metadata` Assessment

### Bronze Transactions — `chain_specific_fees`

Kaia packs one domain for its delegated fee mechanism (unique to Kaia/Klaytn):

```sql
object_construct_keep_null(
    'chain_specific_fees', object_construct_keep_null(
        'fee_payer', lower(rt.fee_payer_hex),        -- Delegated fee payer address (Kaia-unique)
        'priority_fee_per_gas', rt.priority_fee_per_gas  -- Tip to validators
    )
) as additional_chain_metadata,
```

No `l1_settlement_data` domain — Kaia is L1, no L1 fees to track. Gold's `l1_fee` extraction (`additional_chain_metadata:l1_settlement_data:l1_fee::float`) correctly returns NULL.

### Bronze Blocks / Events / Traces — `null::variant`

Correct. No chain-specific metadata for these fact types.

### Hash Validation

`additional_chain_metadata` is NOT in `source_row_hash`. Hash uses underlying source fields directly: `fee_payer_hex` and `priority_fee_per_gas` (lines 186-187 of Bronze transactions). Correct — avoids serializing VARIANT.

---

## Dune-Specific Patterns

### 1. Timezone Conversion

Dune timestamps arrive in America/Los_Angeles timezone. All 4 Bronze models convert:

```sql
CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', rt.block_time)::timestamp_ntz(9) as block_timestamp
```

### 2. Gas Prices in Wei

Unlike Flipside (which provides gas in Gwei, requiring × 1e9 in Bronze), Dune provides gas_price, max_fee_per_gas, max_priority_fee_per_gas, and base_fee_per_gas already in Wei. No conversion needed.

### 3. Hex Value Conversion

Dune provides `VALUE_BINARY` as 64-char zero-padded hex string. Bronze converts via CTE:
- Strip leading zeros with `ltrim`
- Convert hex to number using `repeat('X', len)` format pattern
- Same pattern used for nonce hex conversion in blocks

### 4. Klaytn tx_type Normalization

Bronze transactions CASE maps Klaytn-native string types to EIP-2718 numeric IDs:
- `TxTypeLegacyTransaction` / `Legacy` → 0
- `TxTypeEthereumAccessList` / `AccessList` → 1
- `TxTypeEthereumDynamicFee` / `DynamicFee` → 2
- `Blob` → 3
- Fallback: `try_cast(rt.type as number)` for numeric strings

### 5. Block_date from Dune

Dune provides `BLOCK_DATE` / `DATE` directly in all 4 source tables. RAW passes through as-is. Bronze uses the Dune-provided date (no `block_timestamp::date` computation needed).

### 6. Tx Addresses in Logs and Traces

Dune provides `TX_FROM_HEX`, `TX_TO_HEX` directly in logs and traces. This eliminates the need for Silver enrichment (the JOIN to transactions that Goldsky chains require). All Silver models are correctly deprecated.

---

## Silver Layer Status

| Model | Status | Justification |
|-------|--------|---------------|
| Blocks | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| Transactions | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| Events | Deprecated (`enabled=false`) | Dune provides tx addresses in logs; Gold reads from Bronze |
| Traces | Deprecated (`enabled=false`) | Dune provides tx addresses in traces; Gold reads from Bronze |

All Silver SQL files contain `select null as deprecated` stubs.

---

## Gold Layer — 24-Column Transaction Schema

Verified column set matches expected standard:

```
block_number, block_timestamp, block_date, transaction_hash,
from_address, to_address, origin_function_signature, value,
tx_fee, tx_succeeded, gas_used, effective_gas_price,
transaction_index, chain, artemis_chain_id,
tx_type, gas_price, max_fee_per_gas, max_priority_fee_per_gas, value_precise_raw,
l1_fee,           -- additional_chain_metadata:l1_settlement_data:l1_fee::float (NULL for L1)
input_data,
ingested_at, source_row_hash
```

Gold reads from Bronze directly (no Silver intermediate).

Gold configuration correct:
- `cluster_by=["block_date"]`
- `snowflake_warehouse='NEXTGEN_KAIA_SMALL'`
- `pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KAIA_SMALL', 'NEXTGEN_KAIA_XL')]`

---

## Gold Layer — 41-Column Blocks Schema

Gold blocks NULL-pads fields not available from Dune for Kaia:
- `transaction_count` — NULL (Dune blocks don't provide)
- `mix_hash`, `extra_data`, `sha3_uncles`, `uncle_blocks`, `logs_bloom` — NULL
- `parent_beacon_block_root`, `withdrawals`, `withdrawals_root`, `requests_hash` — NULL
- `blob_gas_used`, `excess_blob_gas` — NULL (not applicable to Kaia)

Builder enrichment uses defaults (no builder seed for Kaia):
- `builder_name` = 'Unknown'
- `builder_censors` = 'Non-Censoring'
- `builder_entity` = 'Unknown'
- `builder_category` = 'Block Proposer'

`block_burn` = `gas_used * base_fee_per_gas` carried through from Bronze.

---

## Legacy Models: Data Gap vs. Derivation Assessment

### Conclusion: No true data gaps. All legacy models are derivations.

No `models/staging/kaia/` exists in nextgen_dbt — legacy models live in the legacy repository. The `KAIA_SPECIFIC_CONDITIONALS.md` development asset thoroughly documents 10+ legacy specialty models and their conditionals.

**Source tracing evidence:**

| Legacy Model | Ultimate Source | Nextgen Equivalent |
|--------------|---------------|-------------------|
| `fact_kaia_events` | Dune `kaia.logs` | `GOLD.KAIA.FACT_EVENTS` |
| `fact_kaia_transactions` | Dune `kaia.transactions` | `GOLD.KAIA.FACT_TRANSACTIONS` |
| `fact_kaia_decoded_events` | `fact_kaia_events` + ABI decode | Gold events + ABI decode |
| `fact_kaia_token_transfers` | Decoded Transfer events | Gold events + Transfer decode |
| `fact_kaia_native_token_transfers` | Traces + transactions | Gold traces + Gold transactions |
| `fact_kaia_fees` | Dune transactions (hardcoded base fee) | Gold transactions + Gold blocks (proper base_fee_per_gas) |
| `fact_kaia_supply_data` | Dune blocks (hardcoded emission rate) | Gold blocks (`block_burn`) + seed config |
| `fact_kaia_foundation_balance` | Dune traces (hardcoded addresses) | Gold traces + protocol_contracts seed |
| `fact_kaia_stablecoin_contracts` | Hardcoded VALUES | `protocol_contracts_seed.csv` (6 contracts migrated) |

### Dependency chain for metrics parity

```
Gold events/transactions/blocks/traces (COMPLETE)
  +-- Decoded events layer (PLANNED -- blocked on unified layer fix)
       +-- Token transfers (ERC-20 Transfer filter)
       +-- Stablecoin transfers (premint address logic required)
       +-- Contract discovery (CREATE/CREATE2 from traces)
            +-- Analytics/metrics layer
                 +-- Fees (use base_fee_per_gas, not hardcoded)
                 +-- Supply data (emission rate + block_burn)
                 +-- Foundation balance
                 +-- Stablecoin metrics (premint address exclusion)
```

The bottleneck is the **decoded events layer**, not the core pipeline.

---

## Kaia-Specific Legacy Conditionals

The `KAIA_SPECIFIC_CONDITIONALS.md` documents 5 macro-level conditionals affecting Kaia:

1. **Address credits/debits:** Kaia excluded from native transfers (data quality workaround — should be fixed in nextgen)
2. **Stablecoin transfers:** Uses `token_transfers` source instead of `decoded_events` (same data, different format) + premint address logic
3. **Stablecoin balances:** Uses `balance_raw / pow(10, num_decimals)` (different balance model structure)
4. **Stablecoin metrics:** Excludes premint addresses from supply calculations
5. **Contract addresses:** Uses Dune traces directly (handled by nextgen standardization)

Key finding: All conditionals are **business logic** (premint addresses) or **source selection** (token_transfers vs decoded_events), not non-standard data flows. The core data pipeline is fully standard.

---

## Issues Found

| Sev | Issue | Details |
|-----|-------|---------|
| P2 (Doc) | Silver schema.yml has phantom columns for disabled models | Silver blocks lists ~30+ columns (network, builder_name, blob_gas_used, withdrawals, etc.) that were never in the Silver SQL. Silver transactions lists blob/auth/signature phantom columns (blob_versioned_hashes, max_fee_per_blob_gas, y_parity, authorization_list, r, s, v, fallback_price). Silver events uses `origin_from_address`/`origin_to_address` naming instead of `tx_from_address`/`tx_to_address`. All cosmetic since models are disabled. |
| P2 (Info) | Kaia-unique `chain_specific_fees` domain | Delegated fee mechanism: `fee_payer` (address paying on behalf of sender) + `priority_fee_per_gas` (validator tip). Only Kaia chain uses this domain. |
| P2 (Info) | Dune timestamps in America/Los_Angeles | All Bronze models correctly convert to UTC via `CONVERT_TIMEZONE`. Consistent across all 4 fact types. |
| P2 (Info) | No true data gaps | All ~10+ legacy specialty models are derivations of data already in Gold. Legacy hardcoded constants (base fee, emission rates, foundation addresses) should be moved to seed/config in nextgen. |
| P2 (Info) | Development asset: `KAIA_SPECIFIC_CONDITIONALS.md` | Thorough analysis of legacy conditional logic. Documents premint address requirements, fee payer logic, and data flow validation. Valuable reference for future specialty model migration. |

---

## Seeds Validation

| Seed | Status |
|------|--------|
| `chains_seed.csv` | PASS — `kaia,evm,eip155,8217,...,layer-1,...,klaytn` |
| `protocol_contracts_seed.csv` | PASS — 6 contracts (2x USDC circle, 3x USDT tether, 1 treasury) |
| `protocols_seed.csv` | PASS — `circle`, `tether`, `unknown` all verified present |
| `dbt_project.yml` | PASS — `enabled: true`, `fact_types: [blocks, events, traces, transactions]` |

---

## Tests Validation

| Level | Test | Present |
|-------|------|---------|
| Bronze | `equal_rowcount` (vs RAW) | All 4 models |
| Bronze | `timestamp_range_match` (vs RAW) | All 4 models |
| Gold | `equal_rowcount` (vs Bronze) | blocks, transactions, events, traces |
| Gold | `compare_to_legacy` | Events (disabled by default, enable with `--vars '{"run_legacy_comparison": true}'`) |
| Gold Txns | `unique` + `not_null` on `transaction_hash` | Present |

---

## Verdict

**PASS.** Kaia is the canonical Dune L1 reference implementation. Clean Dune-specific patterns: America/Los_Angeles → UTC timezone conversion, hex value binary conversion, Klaytn tx_type normalization. Unique `chain_specific_fees` domain packing for Kaia's delegated fee mechanism (`fee_payer` + `priority_fee_per_gas`) — the only chain using this domain. All Silver layers correctly deprecated (Dune provides tx addresses in logs/traces). No legacy staging models in nextgen_dbt; thorough `KAIA_SPECIFIC_CONDITIONALS.md` documents legacy workarounds. All 4 fact types fully implemented. Only P2 informational items flagged. No data gaps — legacy specialty models are entirely derivable from Gold.
