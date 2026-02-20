# Chain Migration Validation Report: Linea

## Summary
- **Migration Date:** 2026-01-29 (initial), 2026-02 (refactored in PR #3079)
- **Re-validation Date:** 2026-02-18
- **Validator:** Claude Code (automated)
- **Status:** DISABLED — Legacy receipt pipeline; Goldsky now provides receipt data directly. Must revisit.
- **Provider:** Goldsky
- **Chain Type:** L2 ZK Rollup (chain_id: 59144)
- **Special Focus:** `additional_chain_metadata` VARIANT pattern review

---

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | PASS | 4 core models migrated; 23 specialty models inventoried |
| 2. Source Schema | PASS | Phantom columns identified and removed; receipts separate parquet handled |
| 2.5. Medallion Architecture | PASS | RAW has no NULL-padding, Bronze has all transforms |
| 3. Bronze Layer | PASS | All transformations correct; `additional_chain_metadata` = NULL (documented) |
| 4. Silver Layer | PASS | Blocks deprecated; txns/events/traces active for receipt join + tx address enrichment |
| 5. Gold Layer | PASS | 24-column slim schema; `l1_fee` extraction returns NULL (correct for Linea) |
| 6. Schema.yml | PASS | All 6 YAML files present; column descriptions complete |
| 7. Project Config | DISABLED | All models `enabled: false` — legacy receipt pipeline must be reconfigured (see Pipeline Note below) |
| 8. Chain Seed | PASS | Metadata verified (ZK rollup, settlement_chain_id=1, DA=ethereum) |
| 9. Protocol Contracts | PASS | 3 stablecoin contracts (USDC, USDT, mUSD); all protocol_codes exist |
| 10. Functional | NOT RUN | Requires Snowflake execution |
| 11. GitHub Integration | PENDING | On PR #3079 branch |

---

## Special Focus: `additional_chain_metadata` Pattern Review

### Architecture Overview

The `additional_chain_metadata` VARIANT column is the central architectural innovation of this branch. It replaces the previous approach of individual override/NULL-padded columns (`has_override`, `override_event_type`, `override_decoded_log`, individual L1 fee columns) with a single domain-structured VARIANT:

1. **Pack at Bronze** — Chain/provider-specific data organized by logical domain keys
2. **Carry through Silver** — Passed through unchanged (or enriched for decoded events)
3. **Selectively unpack at Gold** — Only universal fields extracted (e.g., `l1_fee` for L2 economics)
4. **NULL for chains without data** — Clean cross-chain UNION ALL compatibility

### Domain Convention (from PR #3079 Analysis)

| Domain Key | Purpose | Fact Types | Chains Using |
|-----------|---------|------------|-------------|
| `l1_settlement_data` | L1 data posting costs | transactions | Optimism, Ink, Plasma, Soneium, Worldchain, Unichain, Abstract, HyperEVM |
| `l1_to_l2_deposits_data` | L1-to-L2 deposit fields | transactions | Optimism |
| `blobs` | EIP-4844 blob gas fields | transactions | Ethereum, BSC, Ink |
| `chain_specific_fees` | Non-standard fee mechanics | transactions | Arbitrum, Kaia, Celo, Sei, Monad |
| `decoded_event_data` | Pre-decoded event payloads | events (Silver) | Tempo, Optimism |
| `receipt_metadata` | Block receipt trie data | blocks | Abstract (ZKsync) |
| `eip7702_delegation_data` | EIP-7702 auth lists | transactions | Ethereum |

### Linea-Specific Assessment

Linea uses `null::variant` for `additional_chain_metadata` across all 4 fact types. This is **correct** because:

- **Transactions:** Linea (ZK rollup) embeds L1 costs directly in the gas price — there is no separate `l1_fee` receipt field at the protocol level (unlike OP Stack). The `effectiveGasPrice * gasUsed` = total fee including L1 costs. The `null::variant` is architecturally correct, not a provider gap. See [Linea gas docs](https://docs.linea.build/developers/guides/gas/gas-on-linea).
- **Events:** No decoded event enrichment needed (no TIP-20 or similar protocol).
- **Blocks:** No chain-specific block fields beyond universal EVM header.
- **Traces:** No chain-specific trace fields.

Gold transactions extract `additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee` which returns NULL for Linea — this is the correct behavior. Linea's `tx_fee` already includes L1 costs (same pattern as Arbitrum Nitro). The cross-chain query `tx_fee + COALESCE(l1_fee, 0)` gives accurate total cost.

### Linea-Unique Pattern: Receipt Pipeline

Linea is the only Goldsky chain where receipt data (gas_used, effective_gas_price, contract_address) is delivered in a **separate parquet** from transactions. This creates a unique 5-model Bronze layer:

```
RAW:    raw_linea_transactions + raw_linea_receipts (separate sources)
BRONZE: bronze_linea_transactions + bronze_linea_receipts (separate models)
SILVER: silver_linea_transactions (LEFT JOIN merges them → tx_fee computed here)
GOLD:   gold_linea_transactions (reads from Silver)
```

Other Goldsky chains (Ink, Plasma, etc.) have receipt fields embedded in the transactions parquet, so they compute `tx_fee` at Bronze and go Bronze -> Gold directly.

### Pattern Strengths

1. **Future-proof:** When Goldsky adds L1 fee data for Linea, only `bronze_linea_transactions.sql` needs to change (pack into `additional_chain_metadata:l1_settlement_data`). Gold and unified layers work immediately.
2. **Schema stability:** Adding new chain-specific fields never requires ALTER TABLE on downstream tables.
3. **Cross-chain compatibility:** All chains output `additional_chain_metadata` (NULL or VARIANT), enabling clean UNION ALL in the unified layer.
4. **Selective unpacking:** Gold extracts only universally useful fields (l1_fee). Consumers needing chain-specific data query the VARIANT directly.

### Pipeline Note: DISABLED — Legacy Receipt Pipeline

**All Linea models are set to `enabled: false` in this PR.**

The current Linea pipeline uses a **legacy receipt architecture** where receipt data (gas_used, effective_gas_price, contract_address) comes from a separate Goldsky parquet, requiring:
- A dedicated `raw_linea_receipts` + `bronze_linea_receipts` model pair
- Active Silver layer for a LEFT JOIN to merge receipts into transactions
- Extra complexity vs all other Goldsky chains

**Goldsky now provides receipt data directly in the standard transactions parquet for Linea.** This means the entire receipt pipeline can be simplified:
1. Remove `raw_linea_receipts` and `bronze_linea_receipts`
2. Extract receipt fields directly in `raw_linea_transactions` / `bronze_linea_transactions`
3. Deprecate Silver for transactions (compute `tx_fee` at Bronze like other Goldsky chains)
4. Gold reads from Bronze directly

This is a separate work item — the models are disabled in this PR to avoid shipping the legacy pipeline.

---

### Pattern Risks / Known Issues

1. **P0: Unified Events Layer Stale** — `fact_evm_events.sql` (lines 82-84) still selects `has_override`, `override_event_type`, `override_decoded_log` — columns that no longer exist in any Gold events model. These were replaced by `additional_chain_metadata:decoded_event_data`. The unified layer also does NOT select `additional_chain_metadata`, causing silent loss of Tempo TIP-20 and Optimism genesis transfer metadata. **Mitigation:** Unified/observability models are currently disabled pending this fix.

2. **~~P0~~ P2 (Resolved): Arbitrum L1 Fee NULL** — Arbitrum Nitro embeds L1 cost in `tx_fee`; no separate `l1_fee` receipt field exists. Web-verified against [Arbitrum RPC docs](https://docs.arbitrum.io/build-decentralized-apps/arbitrum-vs-ethereum/rpc-methods). See Arbitrum validation report.

3. **P2 (Informational): Linea L1 Fee NULL** — Architecturally correct. Linea (ZK rollup) embeds L1 costs (data posting + ZK proof verification) directly in the gas price via the priority fee. No separate `l1_fee` receipt field exists at the protocol level — the `effectiveGasPrice * gasUsed` = total cost including L1. Same pattern as Arbitrum Nitro. Web-verified against [Linea gas docs](https://docs.linea.build/developers/guides/gas/gas-on-linea). The `null::variant` for `additional_chain_metadata` is correct.

4. **P2: VARIANT Query Performance** — Deep nested access (`additional_chain_metadata:l1_settlement_data:l1_fee`) requires Snowflake to parse the VARIANT at query time. For Gold tables where `l1_fee` is extracted as a top-level FLOAT column, this is fine (done once at materialize time). But consumers querying Bronze/Silver directly should be aware of VARIANT access costs.

---

## Phase 1: Legacy Completeness

### Core Models Migrated (4/4)
- [x] blocks (RAW -> Bronze -> Gold, Silver deprecated)
- [x] transactions (RAW -> Bronze -> Silver -> Gold, with receipt join)
- [x] events (RAW -> Bronze -> Silver -> Gold, with tx address enrichment)
- [x] traces (RAW -> Bronze -> Silver -> Gold, with tx address enrichment)

### Specialty Models NOT Migrated (expected, separate workflow)
- `fact_linea_stablecoin_transfers.sql`
- `fact_linea_stablecoin_contracts.sql`
- `fact_linea_stablecoin_balances.sql`
- `fact_linea_stablecoin_metrics_all.sql` / `_artemis.sql` / `_p2p.sql`
- `fact_linea_p2p_stablecoin_transfers.sql`
- `fact_linea_token_transfers.sql`
- `fact_linea_decoded_events.sql`
- `fact_linea_contracts.sql` / `dim_linea_contract_addresses.sql`
- `fact_linea_daa.sql` / `fact_linea_rolling_active_addresses.sql`
- `fact_linea_txns.sql` (legacy duplicate)
- `fact_linea_gas_gas_usd_revenue.sql`
- `fact_linea_daily_dex_volumes.sql`
- `fact_linea_address_balances.sql` / `_credits.sql` / `_debits.sql`

---

## Phase 2: RAW Layer Validation

### Compliance Check

| Rule | blocks | transactions | events | traces | receipts |
|------|--------|-------------|--------|--------|----------|
| No NULL-padding | PASS | PASS | PASS | PASS | PASS |
| No LOWER() | PASS | PASS | PASS | PASS | PASS |
| No column renames | PASS | PASS | PASS | PASS | PASS |
| No computed columns | PASS | PASS | PASS | PASS | PASS |
| Type casting only | PASS | PASS | PASS | PASS | PASS |
| Unix timestamp conversion | PASS | PASS | PASS | PASS | N/A |

### Phantom Column Audit (Traces)
Phantom columns properly identified and removed with documentation:
- `reward_type` — Not in Linea parquet (confirmed via LATERAL FLATTEN)
- `error` — Not in Linea parquet (confirmed via LATERAL FLATTEN)
- `trace_id` — Confirmed 0/291M non-null; uses Goldsky `id` instead

---

## Phase 3: Bronze Layer Validation

### Transformation Checklist

| Transformation | blocks | transactions | events | traces | receipts |
|----------------|--------|-------------|--------|--------|----------|
| LOWER() on addresses | PASS | PASS | PASS | PASS | PASS |
| block_date computation | PASS | PASS | PASS | PASS | N/A |
| Chain metadata cross join | PASS | PASS | PASS | PASS | PASS |
| source_row_hash (md5) | PASS | PASS | PASS | PASS | PASS |
| source_unique_id | PASS | PASS | PASS | PASS | PASS |
| additional_chain_metadata | PASS (null) | PASS (null) | PASS (null) | PASS (null) | N/A |

### Unique Key Validation

| Table | Expected | Actual | Status |
|-------|----------|--------|--------|
| blocks | `"block_number"` | `"block_number"` | PASS |
| transactions | `"transaction_hash"` | `"transaction_hash"` | PASS |
| events | `["transaction_hash", "event_index"]` | `["transaction_hash", "event_index"]` | PASS |
| traces | `["transaction_hash", "trace_index"]` | `["transaction_hash", "trace_index"]` | PASS |

---

## Phase 4: Silver Layer Validation

| Model | Status | Reason |
|-------|--------|--------|
| silver_linea_blocks | DEPRECATED (enabled=false) | No enrichment needed; Gold reads Bronze directly |
| silver_linea_transactions | **ACTIVE** | Unique: LEFT JOIN with bronze_receipts for gas_used, effective_gas_price, tx_fee |
| silver_linea_events | **ACTIVE** | Goldsky enrichment: tx_from_address, tx_to_address via join to bronze_transactions |
| silver_linea_traces | **ACTIVE** | Goldsky enrichment: tx_from_address, tx_to_address, origin_function_signature |

Silver transactions correctly:
- Computes `tx_fee = gas_used * coalesce(effective_gas_price, gas_price) / 1e18`
- NULL-pads `tx_succeeded` (receipt_status unavailable from Goldsky Linea)
- NULL-pads `cumulative_gas_used` (unavailable from Goldsky Linea)
- Recomputes `source_row_hash` to include receipt fields

`additional_chain_metadata` is passed through unchanged from Bronze in all Silver models.

---

## Phase 5: Gold Layer Validation

### Transactions Schema (24 columns)

```
Core (15): block_number, block_timestamp, block_date, transaction_hash,
           from_address, to_address, origin_function_signature, value,
           tx_fee, tx_succeeded, gas_used, effective_gas_price,
           transaction_index, chain, artemis_chain_id
Extended (5): tx_type, gas_price, max_fee_per_gas,
              max_priority_fee_per_gas, value_precise_raw
L2 (1): l1_fee (extracted from additional_chain_metadata, NULL for Linea)
Calldata (1): input_data
Operational (2): ingested_at, source_row_hash
```

### Gold Data Flow

| Model | Reads From | Reason |
|-------|-----------|--------|
| gold_linea_blocks | bronze_linea_blocks | Silver deprecated |
| gold_linea_transactions | silver_linea_transactions | Receipt enrichment in Silver |
| gold_linea_events | silver_linea_events | tx address enrichment in Silver |
| gold_linea_traces | silver_linea_traces | tx address enrichment in Silver |

---

## Phase 7: Project Config

- **dbt_project.yml:** `enabled: false` (legacy receipt pipeline — see Pipeline Note), `fact_types: ["blocks", "events", "traces", "transactions"]`
- **Warehouses:** `NEXTGEN_LINEA_SMALL` (default) / `NEXTGEN_LINEA_XL` (pre_hook scale-up)
- **Database/Schema per layer:** RAW.LINEA, BRONZE.LINEA, SILVER.LINEA, GOLD.LINEA

---

## Phase 8: Chain Seed Verification

| Field | Value | Verified |
|-------|-------|----------|
| chain_id_number | 59144 | ChainList |
| native_token_symbol | ETH | Confirmed |
| native_token_decimals | 18 | Confirmed |
| chain_type | layer-2 | Confirmed |
| tech_stack | zk-rollup | L2BEAT |
| da_layer | ethereum | L2BEAT |
| settlement_chain_id | 1 | Ethereum mainnet |
| block_explorer_url | https://lineascan.build | Confirmed |

---

## Phase 9: Protocol Contracts

| Protocol | Address | Type | Status |
|----------|---------|------|--------|
| circle (USDC) | 0x176211869ca2b568f2a7d4ee941e073a821ee1ff | token/erc20/stablecoin | Valid |
| tether (USDT) | 0xa219439258ca9da29e9cc4ce5596924745e12b93 | token/erc20/stablecoin | Valid |
| metamask (mUSD) | 0xaca92e438df0b2401ff60da7e4337b687a2435da | token/erc20/stablecoin | Valid |

All 3 protocol_codes verified in `protocols_seed.csv`.

---

## Recommendations

### Immediate (P0 — Global, not Linea-specific)
1. **Fix unified events layer** — Replace stale `has_override`/`override_event_type`/`override_decoded_log` with `additional_chain_metadata` column in `fact_evm_events.sql`. Already tracked; unified/core models currently disabled.
### Near-term (P1)
2. **Reconfigure Linea pipeline** — Goldsky now provides receipt data directly in the standard transactions parquet. Remove the legacy receipt pipeline (raw_linea_receipts, bronze_linea_receipts), extract receipt fields at RAW/Bronze, deprecate Silver for transactions, simplify to match other Goldsky chains. Re-enable after reconfiguration.

### Documentation
4. The `additional_chain_metadata` domain conventions documented in `PR_3079_REVIEW_ANALYSIS.md` should be promoted to a permanent reference doc.

---

## Unmigrated Models (for tracking)

### Stablecoin
- fact_linea_stablecoin_transfers.sql
- fact_linea_stablecoin_contracts.sql (tack-in with initial supply data)
- fact_linea_stablecoin_balances.sql
- fact_linea_stablecoin_metrics_all.sql
- fact_linea_stablecoin_metrics_artemis.sql
- fact_linea_stablecoin_metrics_p2p.sql
- fact_linea_p2p_stablecoin_transfers.sql
- fact_linea_decoded_events.sql

### Address/Account
- fact_linea_address_balances.sql
- fact_linea_address_credits.sql
- fact_linea_address_debits.sql
- fact_linea_rolling_active_addresses.sql

### Metrics/Aggregations
- fact_linea_daa.sql
- fact_linea_daily_dex_volumes.sql
- fact_linea_gas_gas_usd_revenue.sql
- fact_linea_token_transfers.sql
- fact_linea_txns.sql (legacy duplicate)

### Dimension
- dim_linea_contract_addresses.sql

---

*Re-validated 2026-02-18 by `/validate-final-chain-migration linea`. L1 fee NULL confirmed architecturally correct (web-verified). All models disabled — legacy receipt pipeline to be reconfigured.*
