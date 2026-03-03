# ZkSync -- NextGen Migration Validation Report

**Chain:** ZkSync Era (L2, zk-rollup on Ethereum -- zk-stack)
**Provider:** Dune
**Reference Chain:** Kaia (same Dune provider)
**Validated:** 2026-02-25 (re-validated, comprehensive 8-phase)
**Status:** PASS

---

## Phase Results Summary

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 0 | Orientation | PASS | Dune provider, L2 ZKsync type, all 4 layers present, 21 files total (4 RAW + 4 Bronze + 4 Silver + 4 Gold + 4 schema.yml + 1 sources.yml) |
| 1 | Legacy Completeness | PASS | 9 staging + 4 projects legacy models, all derivations of data already in nextgen Gold |
| 2 | RAW Layer | PASS | No forbidden patterns (no null::, no lower(), no md5/concat_ws/convert_timezone). Type-safety casts only |
| 3 | Bronze Layer | PASS | Correct unique keys, LOWER() on all addresses, CONVERT_TIMEZONE, source_row_hash, additional_chain_metadata with zk_rollup + chain_specific_fees + trace_details domains |
| 4 | Silver Layer | PASS | All 4 models `enabled=false` with stub SQL; Gold reads from Bronze directly |
| 5 | Gold Layer | PASS | Correct config (incremental/merge/cluster_by=block_date), NEXTGEN_ZKSYNC_SMALL warehouse, gold_columns() macro, 24-column slim transactions schema |
| 6 | Schema.yml | PASS | schema.yml present in all 4 layers + sources.yml, additional_chain_metadata documented |
| 7 | Project Config + Seeds | PASS | dbt_project.yml configured, evm_chains_config entry (enabled=false, 4 fact_types), chains_seed.csv row present |
| 8 | Cross-Chain Consistency | PASS | Structurally consistent with Kaia reference, justified differences documented |

---

## Phase 0: Orientation

### Chain Context
- **Provider:** Dune
- **Chain type:** L2 (ZKsync Era, zk-stack)
- **Chain ID:** 324
- **Native token:** ETH (ethereum coingecko_id)
- **Tech stack:** zk-stack
- **DA layer:** ethereum
- **Settlement chain ID:** 1 (Ethereum mainnet)

### File Inventory (21 files total)

| Layer | Files | Count |
|-------|-------|-------|
| RAW | `raw_zksync_blocks.sql`, `raw_zksync_events.sql`, `raw_zksync_transactions.sql`, `raw_zksync_traces.sql`, `schema.yml`, `zksync_sources.yml` | 6 |
| Bronze | `bronze_zksync_blocks.sql`, `bronze_zksync_events.sql`, `bronze_zksync_transactions.sql`, `bronze_zksync_traces.sql`, `schema.yml` | 5 |
| Silver | `silver_zksync_blocks.sql`, `silver_zksync_events.sql`, `silver_zksync_transactions.sql`, `silver_zksync_traces.sql`, `schema.yml` | 5 |
| Gold | `gold_zksync_blocks.sql`, `gold_zksync_events.sql`, `gold_zksync_transactions.sql`, `gold_zksync_traces.sql`, `schema.yml` | 5 |

### Source Configuration

```yaml
sources:
  - name: ZKSYNC_DUNE
    database: zksync_dune
    schema: zksync
    tables:
      - blocks
      - transactions
      - logs        # Dune calls events "logs"
      - traces
```

---

## Phase 1: Legacy Completeness & Data Gap Assessment

**Status: PASS**

### Legacy Model Inventory

**Staging models (9):**

| Model | Source(s) | Type | Nextgen Coverage |
|-------|----------|------|-----------------|
| `fact_zksync_daa_txns_gas_gas_usd` | `zksync_dune.zksync.transactions` + CoinGecko prices | Derivation | Gold transactions provides base data; metrics layer concern |
| `fact_zksync_daily_dex_volumes` | `dune_dex_volumes("zksync")` macro (Dune DEX data) | Derivation | DEX volumes from decoded events; decoded events layer concern |
| `fact_zksync_era_bridge_transfers` | `ETHEREUM_FLIPSIDE.ez_native_transfers` + `ez_decoded_event_logs` | Derivation | Ethereum L1 observations of ZkSync bridge contracts; cross-chain events |
| `fact_zksync_era_bridge_flows` | `fact_zksync_era_bridge_transfers` + Flipside prices | Derivation | Downstream of bridge_transfers |
| `fact_zksync_era_bridge_bridge_daa` | `fact_zksync_era_bridge_transfers` | Derivation | Downstream of bridge_transfers |
| `fact_zksync_era_bridge_bridge_volume` | `fact_zksync_era_bridge_flows` | Derivation | Downstream of bridge_flows |
| `fact_zksync_revenue` | `fact_zksync_daa_txns_gas_gas_usd` + Ethereum Flipside txns + prices | Derivation | L1 cost observation via Ethereum transactions to ZkSync contracts |
| `fact_zksync_rolling_active_addresses` | `rolling_active_addresses("zksync")` macro | Derivation | Metrics layer concern |
| `fact_zksync_supply_data` | `MANUAL_STATIC_TABLES.zksync_daily_supply_data` seed | Derivation | Seed-based supply data |

**Projects models (4):**

| Model | Source(s) | Type | Nextgen Coverage |
|-------|----------|------|-----------------|
| `ez_zksync_metrics` | All staging models above + CoinGecko | Derivation | Metrics aggregation layer; depends on all above |
| `ez_zksync_metrics_by_chain` | `fact_zksync_era_bridge_bridge_volume` | Derivation | Bridge metrics by chain |
| `ez_zksync_bridge_transfers` | `fact_zksync_era_bridge_transfers` | Derivation | View wrapper |
| `__zksync__schema.yml` | Config only | N/A | N/A |

### Data Gap Assessment

**No true data gaps.** All 13 legacy models are derivations of:
1. **ZkSync Dune transactions** -- already in nextgen Gold (`gold_zksync_transactions`)
2. **Ethereum L1 observations** -- bridge contracts on Ethereum (cross-chain, not ZkSync-specific pipeline)
3. **Dune DEX volumes** -- requires decoded events layer
4. **CoinGecko prices** -- external pricing source, metrics layer concern
5. **Manual supply seed** -- static data, not pipeline data

Bottleneck for metrics parity is the decoded events layer, not the core pipeline.

---

## Phase 2: RAW Layer Validation

**Status: PASS**

### Forbidden Pattern Scan

| Pattern | Purpose | Found in RAW? | Status |
|---------|---------|---------------|--------|
| `null::` | NULL padding | NO | PASS |
| `lower(` | Address normalization | NO (only in comments) | PASS |
| `md5(` / `concat_ws` | Row hashing | NO | PASS |
| `convert_timezone` | Timezone conversion | NO | PASS |
| `::date as` (computed) | Type casts only: `DATE::date as DATE`, `BLOCK_DATE::date as block_date` | Acceptable (type enforcement, not transformation) | PASS |

### RAW Column Counts

| Asset | ZkSync Columns | Kaia Columns | Delta | Notes |
|-------|---------------|-------------|-------|-------|
| Blocks | 17 data + 2 audit = 19 | 23 data + 2 audit = 25 | -6 | Missing 3 Merkle root pairs (state_root, transactions_root, receipts_root) |
| Transactions | 25 data + 2 audit = 27 | 28 data + 2 audit = 30 | -3 | Missing value_binary, gas_price_binary, fee_payer/fee_payer_hex, chain_id; Added l1_batch_number, l1_batch_tx_index |
| Events | 25 data + 2 audit = 27 | 25 data + 2 audit = 27 | 0 | ZkSync has L1_BATCH_NUMBER + L1_BATCH_TX_INDEX instead of matching Kaia exactly |
| Traces | 33 data + 2 audit = 35 | 38 data + 2 audit = 40 | -5 | Missing TX_FROM/TX_FROM_HEX, TX_TO/TX_TO_HEX, REVERT_REASON |

All differences are provider-correct: ZkSync Dune source legitimately lacks these columns.

---

## Phase 3: Bronze Layer Validation

**Status: PASS**

### Standard Transformation Checklist

| Check | Status | Details |
|-------|--------|---------|
| LOWER() on addresses | PASS | All hex address columns lowercased across all 4 models |
| CONVERT_TIMEZONE | PASS | `CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', ...)` on all block_time/TIME columns |
| block_date computation | PASS | Passed through from Dune (Dune provides BLOCK_DATE directly) |
| gold_chains_metadata cross join | PASS | All 4 models cross join with `chain = 'zksync' and is_current = true` |
| source_row_hash (md5+concat_ws) | PASS | Present in all 4 models with appropriate field selection |
| source_unique_id | PASS | blocks=hash_hex, transactions=hash_hex, events=md5(hash+index), traces=md5(hash+trace_address) |
| additional_chain_metadata | PASS | Present in all 4 models (see detailed breakdown below) |

### Unique Key Verification

| Asset | Expected | SQL config | schema.yml | Status |
|-------|----------|------------|------------|--------|
| Blocks | `"block_number"` | `unique_key="block_number"` | `unique_key: block_number` | PASS |
| Transactions | `"transaction_hash"` | `unique_key="transaction_hash"` | `unique_key: transaction_hash` | PASS |
| Events | `["transaction_hash", "event_index"]` | `unique_key=["transaction_hash", "event_index"]` | `unique_key: ["transaction_hash", "event_index"]` | PASS |
| Traces | `["transaction_hash", "trace_index"]` | `unique_key=["transaction_hash", "trace_index"]` | `unique_key: ["transaction_hash", "trace_index"]` | PASS |

### additional_chain_metadata Deep Dive (CRITICAL)

| Bronze Model | Domains | Content | Status |
|-------------|---------|---------|--------|
| blocks | `consensus` | `difficulty`, `total_difficulty` | PASS -- matches Kaia |
| transactions | `zk_rollup`, `chain_specific_fees` | `l1_batch_number`, `l1_batch_tx_index`; `priority_fee_per_gas` | PASS -- ZkSync-specific L2 metadata + fee field |
| events | `zk_rollup` | `l1_batch_number`, `l1_batch_tx_index` | PASS -- ZkSync-specific L2 metadata |
| traces | `trace_details` | `call_type`, `address`, `code`, `refund_address` | PASS -- matches Kaia trace pattern |

#### Domain Analysis

- **`zk_rollup` domain (transactions, events):** ZkSync-specific. Packs L1 batch settlement metadata that has no equivalent in Kaia. This is analogous to the `l1_settlement_data` domain used by OP Stack L2s, but with ZK-specific fields (batch number/index vs L1 fee breakdown). This is a new domain not yet documented in PR_3079_REVIEW_ANALYSIS.md Section 2.1.
- **`chain_specific_fees` domain (transactions):** Packs `priority_fee_per_gas` -- matches Sei pattern. This is correct per convention (Section 2.4).
- **`consensus` domain (blocks):** Packs `difficulty` and `total_difficulty` -- matches Kaia exactly.
- **`trace_details` domain (traces):** Packs trace-specific metadata (`call_type`, `address`, `code`, `refund_address`) -- matches Kaia exactly.

### No l1_settlement_data Domain

ZkSync does NOT have `l1_settlement_data` in `additional_chain_metadata`. This is correct: ZkSync's Dune source does not provide L1 fee receipt fields (`l1_fee`, `l1_gas_used`, `l1_gas_price`). Unlike OP Stack L2s or Abstract (which get these from Goldsky parquet), ZkSync's L1 costs are embedded in the gas mechanism. The Gold layer will return NULL for `l1_fee`, which is the correct behavior.

### ZkSync-Specific NULL Padding (Bronze)

| Model | NULL-padded Columns | Reason |
|-------|-------------------|--------|
| blocks | `receipts_root`, `state_root`, `transactions_root`, `transaction_count`, `extra_data`, `logs_bloom` | Not in ZkSync Dune source |
| traces | `tx_from_address`, `tx_to_address`, `revert_reason`, `origin_function_signature` | Not in ZkSync Dune traces |
| events | `origin_function_signature`, `tx_succeeded` | Not provided by Dune in logs |
| transactions | (none) | All columns have real data |

### Override Column Scan

No stale `has_override`, `override_event_type`, or `override_decoded_log` references found anywhere in the zksync directory. PASS.

---

## Phase 4: Silver Layer Validation

**Status: PASS**

All 4 Silver models are correctly disabled with stub SQL:

| Model | `enabled=false`? | Stub SQL? | `group="zksync"`? | Status |
|-------|-----------------|-----------|-------------------|--------|
| `silver_zksync_blocks` | YES | `select null as deprecated` | YES | PASS |
| `silver_zksync_events` | YES | `select null as deprecated` | YES | PASS |
| `silver_zksync_transactions` | YES | `select null as deprecated` | NO (minor) | PASS |
| `silver_zksync_traces` | YES | `select null as deprecated` | NO (minor) | PASS |

**Note:** `silver_zksync_transactions` and `silver_zksync_traces` are missing `group="zksync"` in their config block. This is cosmetic since the models are disabled, and the `dbt_project.yml` sets `+group: zksync` at the directory level.

### Justification for Silver Deprecation

Per PR_3079_REVIEW_ANALYSIS.md Section 3: Dune provides `tx_from_address` and `tx_to_address` directly in RAW logs. Silver's primary purpose (enriching events with transaction addresses via JOIN) is unnecessary for Dune chains. Gold reads Bronze directly.

### Gold Source Verification

All 4 Gold models reference Bronze (NOT Silver):
- `gold_zksync_blocks` -> `ref("bronze_zksync_blocks")`
- `gold_zksync_events` -> `ref("bronze_zksync_events")`
- `gold_zksync_transactions` -> `ref("bronze_zksync_transactions")`
- `gold_zksync_traces` -> `ref("bronze_zksync_traces")`

No references to `silver_zksync_*` in Gold layer. VERIFIED.

---

## Phase 5: Gold Layer Validation

**Status: PASS**

### Configuration Check

| Property | Expected | gold_blocks | gold_events | gold_transactions | gold_traces |
|----------|----------|-------------|-------------|-------------------|-------------|
| materialized | `"incremental"` | YES | YES | YES | YES |
| incremental_strategy | `"merge"` | YES | YES | YES | YES |
| cluster_by | `["block_date"]` | YES | YES | YES | YES |
| database | `"GOLD"` | YES | YES | YES | YES |
| schema | `"ZKSYNC"` | YES | YES | YES | YES |
| snowflake_warehouse | `NEXTGEN_ZKSYNC_SMALL` | YES | YES | YES | YES |
| dynamic_warehouse_prehook | `('NEXTGEN_ZKSYNC_SMALL', 'NEXTGEN_ZKSYNC_XL')` | YES | YES | YES | YES |
| gold_columns() macro | Used | YES | YES | YES | YES |

### Gold Transactions -- 24-Column Slim Schema

Verified against `gold_schema()` macro (`macros/config/gold_schema.sql`). The `gold_columns('evm', 'transactions')` call produces exactly 24 columns:

| # | Column | Present |
|---|--------|---------|
| 1 | block_number | YES |
| 2 | block_timestamp | YES |
| 3 | block_date | YES |
| 4 | transaction_hash | YES |
| 5 | from_address | YES |
| 6 | to_address | YES |
| 7 | origin_function_signature | YES |
| 8 | value | YES |
| 9 | tx_fee | YES |
| 10 | tx_succeeded | YES |
| 11 | gas_used | YES |
| 12 | effective_gas_price | YES |
| 13 | transaction_index | YES |
| 14 | chain | YES |
| 15 | artemis_chain_id | YES |
| 16 | tx_type | YES |
| 17 | gas_price | YES |
| 18 | max_fee_per_gas | YES |
| 19 | max_priority_fee_per_gas | YES |
| 20 | value_precise_raw | YES |
| 21 | additional_chain_metadata | YES |
| 22 | input_data | YES |
| 23 | ingested_at | YES |
| 24 | source_row_hash | YES |

Gold schema.yml documents exactly 24 columns. PASS.

### Gold Transactions -- l1_fee Extraction

ZkSync does NOT have `l1_fee` extraction at Gold. This is correct:
- ZkSync Dune source does not provide L1 fee receipt fields
- No `l1_settlement_data` domain in `additional_chain_metadata`
- Gold `additional_chain_metadata` passes through the VARIANT as-is (contains `zk_rollup` + `chain_specific_fees` domains)
- Downstream consumers querying `additional_chain_metadata:l1_settlement_data:l1_fee::float` will get NULL, which is correct

### No Stale Columns in Gold

No `source_unique_id`, `updated_at` (as standalone -- it's computed fresh via `current_timestamp::timestamp_ntz as updated_at` in gold_columns macro), `source_system` (blocks/traces have it from gold_columns macro), or other pipeline-internal columns found. All Gold models use the `gold_columns()` macro exclusively. PASS.

---

## Phase 6: Schema.yml Validation

**Status: PASS**

### File Existence

| Layer | schema.yml Present? | Additional Config Files | Status |
|-------|-------------------|------------------------|--------|
| RAW | YES (`schema.yml`) | YES (`zksync_sources.yml`) | PASS |
| Bronze | YES | -- | PASS |
| Silver | YES | -- | PASS |
| Gold | YES | -- | PASS |

### additional_chain_metadata Documentation

| Layer | Documented? | Content Accurate? | Status |
|-------|------------|-------------------|--------|
| Bronze blocks | YES | "consensus.difficulty and consensus.total_difficulty" | PASS |
| Bronze transactions | YES | "zk_rollup.l1_batch_number, zk_rollup.l1_batch_tx_index, chain_specific_fees.priority_fee_per_gas" | PASS |
| Bronze events | YES | "zk_rollup.l1_batch_number, zk_rollup.l1_batch_tx_index" | PASS |
| Bronze traces | YES | "trace_details.call_type, trace_details.address, trace_details.code, trace_details.refund_address" | PASS |
| Gold transactions | YES | "zk_rollup ... and chain_specific_fees (priority_fee_per_gas)" | PASS |
| Gold events | YES | "zk_rollup.l1_batch_number, zk_rollup.l1_batch_tx_index" | PASS |
| Gold traces | YES | "trace_details.call_type, ..." | PASS |
| Gold blocks | YES | "consensus.difficulty and consensus.total_difficulty" | PASS |

### Test Definitions

| Layer | Model | equal_rowcount | timestamp_range_match | Column Tests |
|-------|-------|---------------|----------------------|-------------|
| Bronze | blocks | YES (vs raw) | YES | -- |
| Bronze | transactions | YES (vs raw) | YES | -- |
| Bronze | events | YES (vs raw) | YES | -- |
| Bronze | traces | YES (vs raw) | YES | -- |
| Gold | blocks | YES (vs bronze) | -- | -- |
| Gold | transactions | YES (vs bronze) | -- | unique + not_null on transaction_hash |
| Gold | events | YES (vs bronze) | -- | -- |
| Gold | traces | YES (vs bronze) | -- | -- |

---

## Phase 7: Project Configuration + Seeds

**Status: PASS**

### dbt_project.yml

```yaml
zksync:
  +group: zksync
  dune:
    raw:
      +database: RAW
      +schema: ZKSYNC
      +materialized: view    # Overridden by model-level config (incremental)
    bronze:
      +database: BRONZE
      +schema: ZKSYNC
      +materialized: incremental
    silver:
      +database: SILVER
      +schema: ZKSYNC
      +materialized: incremental
    gold:
      +database: GOLD
      +schema: ZKSYNC
      +materialized: incremental
```

Note: RAW `+materialized: view` is overridden by each RAW model's `{{ config(materialized="incremental", ...) }}`. Model-level config takes precedence per dbt's merge rules.

### evm_chains_config.sql Entry

```python
{'name': 'zksync', 'model_ref': 'gold_zksync', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']}
```

- `name`: `zksync` -- correct
- `model_ref`: `gold_zksync` -- correct (matches `gold_zksync_*.sql` naming)
- `enabled`: `false` -- correct for initial migration (not yet promoted to unified layer)
- `fact_types`: All 4 types -- correct

### chains_seed.csv Entry

Row present with values:

| Field | Value | Status |
|-------|-------|--------|
| chain | zksync | PASS |
| vm_type | evm | PASS |
| chain_id_format | eip155 | PASS |
| chain_id_number | 324 | PASS |
| legacy_chain_agnostic_id | eip155:324 | PASS |
| native_token_symbol | ETH | PASS |
| native_token_decimals | 18 | PASS |
| chain_type | layer-2 | PASS |
| chain_category | smart-contracts | PASS |
| coingecko_id | ethereum | PASS |
| gas_token_symbol | ETH | PASS |
| gas_token_decimals | 18 | PASS |
| gas_token_coingecko_id | ethereum | PASS |
| settlement_chain_id | 1 | PASS |
| tech_stack | zk-stack | PASS |
| da_layer | ethereum | PASS |
| display_name | zkSync Era | PASS |
| is_stablecoin_supported | TRUE | PASS |
| is_bam_supported | TRUE | PASS |
| is_expensive | FALSE | PASS |
| is_testnet | FALSE | PASS |
| is_active | TRUE | PASS |

### Protocol Contracts

No protocol contracts found in `protocol_contracts_seed.csv` for zksync. Expected for initial chain migration.

---

## Phase 8: Cross-Chain Consistency

**Status: PASS**

### Bronze Transactions: ZkSync vs Kaia (Dune Reference)

| Column | ZkSync | Kaia | Justified? |
|--------|--------|------|-----------|
| block_number | YES | YES | -- |
| block_timestamp | YES | YES | -- |
| block_date | YES | YES | -- |
| transaction_hash | YES | YES | -- |
| from_address | YES | YES | -- |
| to_address | YES | YES | -- |
| origin_function_signature | YES | YES | -- |
| value | YES (try_to_double) | YES (hex conversion) | YES -- different source format (scientific notation vs hex) |
| value_precise_raw | YES | YES | -- |
| value_precise | YES | YES | -- |
| tx_fee | YES | YES | -- |
| tx_fee_precise | YES | YES | -- |
| tx_succeeded | YES | YES | -- |
| tx_type | YES (standard names) | YES (Klaytn names) | YES -- different upstream type strings |
| nonce | YES | YES | -- |
| transaction_index | YES | YES | -- |
| input_data | YES | YES | -- |
| gas_price | YES (NUMBER->FLOAT) | YES (FLOAT->FLOAT) | YES -- different upstream precision |
| effective_gas_price | YES | YES | -- |
| gas_used | YES | YES | -- |
| gas_limit | YES | YES | -- |
| cumulative_gas_used | YES | YES | -- |
| max_fee_per_gas | YES | YES | -- |
| max_priority_fee_per_gas | YES | YES | -- |
| access_list | YES | YES | -- |
| source_unique_id | YES | YES | -- |
| additional_chain_metadata | zk_rollup + chain_specific_fees | chain_specific_fees only | YES -- ZkSync has L2 batch metadata |
| artemis_chain_id | YES | YES | -- |
| chain | YES | YES | -- |
| vm_type | YES | YES | -- |
| source_system | YES | YES | -- |
| ingested_at | YES | YES | -- |
| updated_at | YES | YES | -- |
| source_row_hash | YES | YES | -- |

All differences are justified by the different chain architectures (L2 ZK-rollup vs L1).

### additional_chain_metadata Packing: ZkSync vs Kaia

| Domain | ZkSync | Kaia | Notes |
|--------|--------|------|-------|
| Blocks: `consensus` | `difficulty`, `total_difficulty` | `difficulty`, `total_difficulty` | Identical |
| Transactions: `chain_specific_fees` | `priority_fee_per_gas` | `fee_payer`, `priority_fee_per_gas` | ZkSync lacks delegated fee payer |
| Transactions: `zk_rollup` | `l1_batch_number`, `l1_batch_tx_index` | -- | ZkSync-specific L2 metadata |
| Events: `zk_rollup` | `l1_batch_number`, `l1_batch_tx_index` | -- (null::variant) | ZkSync has L2 batch metadata on events |
| Traces: `trace_details` | `call_type`, `address`, `code`, `refund_address` | `call_type`, `address`, `code`, `refund_address` | Identical |

---

## ZkSync-Specific Implementation Notes

### Value Handling (Transactions)
- ZkSync does NOT have `value_binary` (hex string) like Kaia
- Instead, `VALUE` is a VARCHAR containing scientific notation (e.g., `'1.5e+20'`)
- Bronze uses `try_to_double(value)` to parse it (via `converted_values` CTE)
- This is a correct adaptation for ZkSync's Dune source format

### Gas Price (Transactions)
- ZkSync: `gas_price::number(19,0)` -- integer Wei, used directly
- Kaia: `gas_price::number(38,0)` cast to FLOAT -- also integer but with different upstream precision
- Both are correctly handled in their respective Bronze layers

### Trace Index Computation
- Both ZkSync and Kaia compute `trace_index` via `ROW_NUMBER()` over `TRACE_ADDRESS` parsed as JSON array
- Implementation is identical between the two chains

### TX Type Normalization
- ZkSync uses standard EVM type names (`Legacy`, `AccessList`, `DynamicFee`, `Blob`)
- Kaia uses Klaytn-specific names (`TxTypeLegacyTransaction`, `TxTypeEthereumAccessList`, etc.)
- Both correctly normalize to EIP-2718 numeric IDs in Bronze

### Nonce Hex Conversion (Blocks)
- Both ZkSync and Kaia use the same hex-to-number pattern for NONCE_HEX
- Strip `0x`, ltrim leading zeros, use `repeat('X', length)` format pattern
- Implementation is identical between the two chains

---

## Final Status: PASS

All 8 validation phases pass. The ZkSync NextGen dbt migration is correctly implemented with:
- Proper medallion architecture separation (no forbidden patterns in RAW, all required patterns in Bronze)
- Correct NULL-padding for ZkSync-specific missing columns (Merkle roots in blocks, TX addresses in traces)
- Correct packing of ZkSync L2 rollup metadata (`l1_batch_number`, `l1_batch_tx_index`) into `additional_chain_metadata` `zk_rollup` domain
- `chain_specific_fees` domain with `priority_fee_per_gas` on transactions (matches Sei/Kaia pattern)
- `trace_details` domain on traces (matches Kaia pattern exactly)
- Proper handling of ZkSync's scientific notation VALUE field (vs Kaia's hex VALUE_BINARY)
- No `l1_settlement_data` domain (correct -- Dune does not provide L1 fee receipt fields for ZkSync)
- Silver correctly deprecated for all 4 fact types (Dune provides tx addresses in logs)
- All schema.yml files present with comprehensive and accurate documentation
- Chain seed correctly configured (chain_id=324, ETH native token, zk-stack, layer-2)
- Gold layer uses `gold_columns()` macro for schema standardization (24-column slim transactions)
- 13 legacy models all traced -- all derivations, no true data gaps

No P0 or P1 issues found. Ready for production enablement.
