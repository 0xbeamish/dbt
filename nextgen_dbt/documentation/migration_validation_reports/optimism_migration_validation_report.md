# Optimism -- NextGen Migration Validation Report

**Chain:** Optimism (OP Stack L2)
**Provider:** Flipside
**PR:** #3079 (`akhil/nextgen-god-branch`)
**Validated:** 2026-02-18 (initial) | 2026-03-04 (re-validated, post-refactor)
**Status:** PASS

---

## Phase Results

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 0 | Orientation | PASS | Flipside L2 OP Stack, 4 fact types, 28 model files (4 RAW + 4 RAW genesis + 8 Bronze + 4 Silver + 4 Gold + 4 schema.yml) |
| 1 | Legacy Completeness & Data Gaps | PASS | ~55 legacy staging models traced -- all derivations, no true data gaps (genesis already handled) |
| 2 | RAW Layer | PASS | No forbidden patterns (no `null::`, `lower()`, `::date as`, `md5`, `concat_ws`) |
| 3 | Bronze Layer | PASS | `additional_chain_metadata` correctly packs `l1_settlement_data` + `l1_to_l2_deposits_data` on transactions; `blobs` + `consensus` on blocks |
| 4 | Silver Layer | PASS | 3 deprecated, events ACTIVE for genesis UNION |
| 5 | Gold Layer | PASS | All 4 models use `gold_columns()` macro; 24-col transactions, 26-col blocks, 27-col events, 34-col traces |
| 6 | Schema.yml | PASS (P2 docs) | Bronze blocks schema.yml has 11 phantom columns; Gold blocks/events `additional_chain_metadata` description says NULL but model packs data |
| 7 | Project Config | PASS | Implicitly enabled (no `+enabled: false`), all 4 layer configs present |
| 8 | Cross-Chain | PASS | Matches Base (Flipside OP Stack) pattern for `additional_chain_metadata` domains |

---

## Phase 0: Orientation

- **Provider:** Flipside (imported database `OPTIMISM_FLIPSIDE`)
- **Chain type:** Layer-2, OP Stack, settlement on Ethereum
- **Chain ID:** 10
- **Fact types:** blocks, events, traces, transactions (all 4)
- **Architecture:** RAW -> Bronze -> Silver (events only, ACTIVE; others deprecated) -> Gold
- **Special patterns:** 4 genesis stablecoin transfer models (DAI, USDC.e, USDT, sUSD) for regenesis event (2021-11-11)
- **Reference chains:** Base (Flipside OP Stack), Ink (Goldsky OP Stack)

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Conclusion: No true data gaps. All legacy models are derivations.

**Legacy model count:** ~55 staging models + project models traced. Every legacy model traces back to Flipside sources already captured in nextgen Gold.

| Legacy Source | What It Really Is | Nextgen Equivalent |
|---------------|-------------------|-------------------|
| `source('*_FLIPSIDE', 'fact_event_logs')` | Raw event logs | `GOLD.OPTIMISM.FACT_EVENTS` |
| `source('*_FLIPSIDE', 'ez_decoded_event_logs')` | Decoded `fact_event_logs` | Gold events + ABI decode |
| `source('*_FLIPSIDE', 'ez_native_transfers')` | Filtered `fact_traces` (value > 0) | `GOLD.OPTIMISM.FACT_TRACES` |
| `source('*_FLIPSIDE', 'ez_token_transfers')` | Decoded Transfer events from `fact_event_logs` | Gold events + Transfer decode |
| `source('*_FLIPSIDE', 'fact_transactions')` | Raw transactions | `GOLD.OPTIMISM.FACT_TRANSACTIONS` |
| Hardcoded VALUES / Seeds | External/manual data | Seed CSVs |

### Legacy categorization

| Category | Models | Where in Nextgen |
|----------|--------|-----------------|
| **Token/stablecoin/native transfers** | `fact_optimism_token_transfers`, `native_transfers`, `stablecoin_transfers`, `filtered_token_transfers` | **Decoded events / trace-derived layer** (post-Gold) |
| **Decoded events** | `fact_optimism_decoded_events` | **Unified decoded events model** (planned) |
| **Bridge, DEX, revenue** | `fact_optimism_bridge_*`, `daily_dex_volumes`, `revenue_share` | **Decoded events layer** |
| **Supply/tokenomics** | 10 models in `projects/raw/supply_metrics/` | **Seed CSVs** + **decoded events** |
| **Metrics/analytics** | `ez_optimism_metrics*`, retention, stablecoin rollups, P2P | **Analytics/metrics layer** |
| **Cross-chain** | `fact_optimism_l1_data_cost` | **Superseded** -- nextgen has per-tx `l1_fee` natively |
| **Wallet dimensions** | `dim_optimism_wallet_*` | Separate modeling concern |

### Dependency chain for metrics parity

```
Gold events/traces (COMPLETE)
  -> Decoded events layer (PLANNED -- blocked on unified layer fix)
       |-> Token transfers (stablecoin, ERC-20, native)
       |-> Bridge events
       |-> DEX swap events
       |-> Mints/burns
       -> Revenue vault transfers
            -> Analytics/metrics layer
                 |-> ez_optimism_metrics (master)
                 |-> Stablecoin metrics
                 |-> Supply metrics (+ seed CSVs)
                 -> All other ez_* models
```

The bottleneck is the **decoded events layer**, not the core pipeline.

---

## Phase 2: RAW Layer Validation

### Step 2.1: Forbidden Pattern Scan

| Pattern | Found | Status |
|---------|-------|--------|
| `null::` (NULL-padding) | None | PASS |
| `lower()` (address normalization) | None | PASS |
| `::date as` (date derivation) | None | PASS |
| `md5()` / `concat_ws()` (hashing) | None | PASS |

RAW layer is pure extraction + type casting. No transformations.

### Step 2.2: RAW Model Inventory

| Model | Source | Unique Key | Materialized |
|-------|--------|-----------|--------------|
| `raw_optimism_blocks` | `OPTIMISM_FLIPSIDE.fact_blocks` | `block_number` | incremental |
| `raw_optimism_transactions` | `OPTIMISM_FLIPSIDE.fact_transactions` | `tx_hash` | incremental |
| `raw_optimism_events` | `OPTIMISM_FLIPSIDE.fact_event_logs` | `[tx_hash, event_index]` | incremental |
| `raw_optimism_traces` | `OPTIMISM_FLIPSIDE.fact_traces` | `[tx_hash, trace_index]` | incremental |
| `raw_optimism_genesis_dai_transfers` | `OPTIMISM_GENESIS_LANDING` | N/A | table |
| `raw_optimism_genesis_usdce_transfers` | `OPTIMISM_GENESIS_LANDING` | N/A | table |
| `raw_optimism_genesis_usdt_transfers` | `OPTIMISM_GENESIS_LANDING` | N/A | table |
| `raw_optimism_genesis_susd_transfers` | `OPTIMISM_GENESIS_LANDING` | N/A | table |

### Step 2.3: RAW Transactions -- L2-Specific Columns

Optimism RAW transactions correctly extracts 13 OP Stack-specific columns not found in L1 chains:
- L1 settlement: `l1_fee`, `l1_fee_precise_raw`, `l1_fee_precise`, `l1_fee_scalar`, `l1_gas_used`, `l1_gas_price`, `l1_base_fee_scalar`, `l1_blob_base_fee`, `l1_blob_base_fee_scalar` (9 fields)
- L1->L2 deposits: `mint`, `mint_precise_raw`, `mint_precise`, `source_hash` (4 fields)

---

## Phase 3: Bronze Layer Validation

### Step 3.1: Standard Transformation Checklist

| Transformation | Blocks | Transactions | Events | Traces |
|----------------|--------|-------------|--------|--------|
| `lower()` on addresses | miner | from_address, to_address | contract_address, tx_from_address, tx_to_address | from_address, to_address, tx_from_address, tx_to_address |
| `block_date` computed | Yes | Yes | Yes | Yes |
| Chain metadata cross join | Yes | Yes | Yes | Yes |
| `source_row_hash` (md5) | Yes | Yes | Yes | Yes |
| `additional_chain_metadata` | blobs + consensus | l1_settlement_data + l1_to_l2_deposits_data | null::variant | null::variant |
| Column renames | tx_count -> transaction_count | tx_hash -> transaction_hash, tx_position -> transaction_index | tx_hash -> transaction_hash, tx_position -> transaction_index, origin_from/to -> tx_from/to_address | tx_hash -> transaction_hash, tx_position -> transaction_index, origin_from/to -> tx_from/to_address, trace_address -> identifier |
| Gas price conversion | N/A | Gwei -> Wei (* 1e9) | N/A | N/A |
| `topic_data` computed | N/A | N/A | Yes | N/A |
| `source_unique_id` | fact_blocks_id | fact_transactions_id | fact_event_logs_id | fact_traces_id |

### Step 3.2: `additional_chain_metadata` Deep Dive

**Bronze Transactions** -- 2 domains, 13 fields:

```sql
object_construct_keep_null(
    'l1_settlement_data', object_construct_keep_null(
        'l1_fee', l1_fee,                          -- Total L1 data posting fee (ETH float)
        'l1_fee_precise_raw', l1_fee_precise_raw,   -- Raw uint256 string (wei)
        'l1_fee_precise', l1_fee_precise,            -- Precise string (ETH)
        'l1_fee_scalar', l1_fee_scalar,              -- Pre-Ecotone scalar
        'l1_gas_used', l1_gas_used,                  -- Estimated L1 gas for tx data
        'l1_gas_price', l1_gas_price,                -- L1 base fee at processing time
        'l1_base_fee_scalar', l1_base_fee_scalar,    -- Ecotone base fee scalar
        'l1_blob_base_fee', l1_blob_base_fee,        -- EIP-4844 blob gas price
        'l1_blob_base_fee_scalar', l1_blob_base_fee_scalar  -- Blob gas scalar
    ),
    'l1_to_l2_deposits_data', object_construct_keep_null(
        'mint', mint,                    -- ETH minted on L2 from L1 deposit
        'mint_precise_raw', mint_precise_raw,
        'mint_precise', mint_precise,
        'source_hash', source_hash       -- Bytes32 identifying L1 deposit origin
    )
)
```

Matches Base (Flipside OP Stack) exactly -- same 2 domains, same 13 fields, same key names.

**Bronze Blocks** -- 2 domains:

```sql
object_construct_keep_null(
    'blobs', object_construct_keep_null(
        'blob_gas_used', rb.blob_gas_used,
        'excess_blob_gas', rb.excess_blob_gas
    ),
    'consensus', object_construct_keep_null(
        'difficulty', rb.difficulty,
        'total_difficulty', rb.total_difficulty,
        'mix_hash', rb.mix_hash,
        'sha3_uncles', rb.sha3_uncles,
        'uncle_blocks', rb.uncle_blocks,
        'parent_beacon_block_root', rb.parent_beacon_block_root,
        'withdrawals', rb.withdrawals,
        'withdrawals_root', rb.withdrawals_root
    )
)
```

Matches Base blocks pattern. Note: Most consensus fields will be NULL/0 for Optimism (OP Stack doesn't have PoW/uncle blocks/withdrawals), but packing is correct per convention (pack if present in source).

**Bronze Events / Traces** -- `null::variant`. Correct -- no chain-specific event or trace data.

**Bronze Genesis Events** -- `decoded_event_data` domain:

```sql
object_construct_keep_null(
    'decoded_event_data', object_construct_keep_null(
        'event_type', 'genesis_transfer',
        'decoded_log', object_construct(
            'from', '0x0000000000000000000000000000000000000000',
            'to', to_address,
            'value', balance_raw
        )
    )
)
```

This is the UNION ALL tack-in pattern -- Bronze builds complete synthetic event rows with pre-decoded structures. Silver UNIONs with regular events. Reference implementation for pre-decoded data.

### Step 3.3: Verify No Stale Override Columns

Searched all model files and schema.yml for `override_decoded_log`, `has_override`, `override_event_type`. Only found in comments explaining the migration from old to new pattern. No functional references to old override columns. **PASS.**

### Step 3.4: Hash Validation

`additional_chain_metadata` is NOT in `source_row_hash`. Hash uses underlying fields directly. Correct -- avoids serializing VARIANT.

**Minor inconsistency vs Base:** Optimism's transactions hash includes 18 fields (adds `l1_fee_precise_raw` but omits `l1_fee_scalar`, `l1_base_fee_scalar`, `l1_blob_base_fee`, `l1_blob_base_fee_scalar`, `mint`, `source_hash`). Base's hash includes 23 fields covering all L1+deposit fields. This means Optimism's hash won't detect changes to scalar/blob/deposit fields. See P2 finding below.

---

## Phase 4: Silver Layer Validation

| Model | Status | Justification |
|-------|--------|---------------|
| Blocks | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| Transactions | Deprecated (`enabled=false`) | No genesis txns (unlike Ethereum); Gold reads from Bronze |
| **Events** | **ACTIVE** | UNIONs `bronze_optimism_events` with 4 genesis stablecoin transfer models (~178,916 synthetic Transfer events). Only included on `--full-refresh`. |
| Traces | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |

Silver events correctly:
- Passes through all columns including `additional_chain_metadata` (line 93)
- Uses `{% if not is_incremental() %}` to conditionally UNION genesis data only on full refresh
- Applies `build_hash_based_filter` for incremental change detection
- Has `cluster_by=["block_date"]`

---

## Phase 5: Gold Layer Validation

### Step 5.1: Configuration Check

| Model | Warehouse | cluster_by | Unique Key | Source |
|-------|-----------|------------|-----------|--------|
| `gold_optimism_blocks` | `NEXTGEN_OPTIMISM_SMALL` / `NEXTGEN_OPTIMISM_XL` | `block_date` | `block_number` | Bronze |
| `gold_optimism_transactions` | `NEXTGEN_OPTIMISM_SMALL` / `NEXTGEN_OPTIMISM_XL` | `block_date` | `transaction_hash` | Bronze |
| `gold_optimism_events` | `NEXTGEN_OPTIMISM_SMALL` / `NEXTGEN_OPTIMISM_XL` | `block_date` | `[transaction_hash, event_index]` | Silver |
| `gold_optimism_traces` | `NEXTGEN_OPTIMISM_SMALL` / `NEXTGEN_OPTIMISM_XL` | `block_date` | `[transaction_hash, trace_index]` | Bronze |

All Gold models use `{{ gold_columns('evm', '<fact_type>') }}` macro. All use `full_refresh=var("allow_full_refresh_chains", false)`.

### Step 5.2: Gold Column Counts

| Fact Type | Expected | Actual | Status |
|-----------|----------|--------|--------|
| Transactions | 24 | 24 | PASS |
| Blocks | 26 | 26 | PASS |
| Events | 27 | 27 | PASS |
| Traces | 34 | 34 | PASS |

### Step 5.3: `additional_chain_metadata` Passthrough

- **Transactions:** VARIANT passes through from Bronze. Downstream can extract `l1_fee` via `additional_chain_metadata:l1_settlement_data:l1_fee::float`.
- **Blocks:** VARIANT passes through from Bronze with `blobs` + `consensus` domains.
- **Events:** VARIANT passes through from Silver (NULL for regular events, `decoded_event_data` for genesis).
- **Traces:** VARIANT is `null::variant` -- correct passthrough.

### Step 5.4: No Stale Columns

Gold models use `gold_columns()` macro exclusively -- no hardcoded column lists. No `l1_fee` as promoted column. No override columns. **PASS.**

### Step 5.5: Gold Tests

All 4 Gold models have `dbt_utils.equal_rowcount` tests comparing to their upstream source (Bronze or Silver). **PASS.**

---

## Phase 6: Schema.yml Validation

### Step 6.1: File Existence

| Layer | schema.yml | Status |
|-------|-----------|--------|
| RAW | `raw/schema.yml` + `raw/optimism_sources.yml` | Present |
| Bronze | `bronze/schema.yml` | Present |
| Silver | `silver/schema.yml` | Present |
| Gold | `gold/schema.yml` | Present |

### Step 6.2: Schema.yml Issues

**Bronze blocks schema.yml has 11 phantom columns** (P2): `network`, `mix_hash`, `blob_gas_used`, `excess_blob_gas`, `difficulty`, `sha3_uncles`, `uncle_blocks`, `parent_beacon_block_root`, `withdrawals`, `withdrawals_root`, `total_difficulty`. These fields are packed into `additional_chain_metadata` VARIANT in the SQL but still listed as top-level columns in schema.yml. SQL outputs 27 columns; schema.yml documents 38.

**Bronze blocks `additional_chain_metadata` description says "NULL for Optimism"** (P2): Model packs `blobs` + `consensus` domains but description says "NULL for Optimism - no chain-specific block fields".

**Gold blocks `additional_chain_metadata` description says "NULL for Optimism"** (P2): Same issue -- model passes through packed VARIANT from Bronze but description says "NULL for Optimism - no chain-specific block fields".

**Bronze transactions `additional_chain_metadata` description** (P2): Description correctly documents the 2 domains and 13 fields. Good.

### Step 6.3: Stale Override References

No `override_decoded_log`, `has_override`, or `override_event_type` references found in any schema.yml. Previously flagged references have been cleaned up. **PASS.**

---

## Phase 7: Project Config + Seeds

### dbt_project.yml

- Optimism is implicitly enabled (no `+enabled: false`)
- All 4 layers configured: RAW/Bronze/Silver/Gold with correct database/schema mappings
- Group set to `optimism`
- No `fact_types` variable used (all models present in filesystem)

### Seeds

| Seed | Status | Details |
|------|--------|---------|
| `chains_seed.csv` | PASS | `optimism,evm,eip155,10,...,layer-2,...,op-stack,ethereum` |
| `protocol_contracts_seed.csv` | PASS | 14 contracts: 10 stablecoins (USDC, USDC.e, DAI, USDT, FRAX, DOLA, crvUSD, sUSD, BUIDL, WTGXX, SBC, USDGLO) + WETH + OP token + canonical bridge |
| `protocols_seed.csv` | PASS | All 14 protocol codes verified present: circle, dai, tether, frax, inverse, curve, synthetix, blackrock, wisdomtree, wrapped_eth, optimism, brale, usdglo |

---

## Phase 8: Cross-Chain Consistency

### vs Base (Flipside OP Stack L2)

| Aspect | Optimism | Base | Match |
|--------|----------|------|-------|
| Provider | Flipside | Flipside | Yes |
| RAW L1 fee columns | 13 fields | 13 fields | Yes |
| Bronze `l1_settlement_data` domain | 9 fields | 9 fields | Yes |
| Bronze `l1_to_l2_deposits_data` domain | 4 fields | 4 fields | Yes |
| Bronze blocks `additional_chain_metadata` | blobs + consensus | blobs + consensus | Yes |
| Gold `gold_columns()` usage | All 4 models | All 4 models | Yes |
| Silver events ACTIVE | Yes (genesis UNION) | No (no genesis) | Expected difference |
| Hash fields (transactions) | 18 fields | 23 fields | **Inconsistency** (see P2) |

### vs Ink/Worldchain/Soneium (Goldsky OP Stack L2)

Key difference is provider (Flipside vs Goldsky). Goldsky chains extract from parquet; Flipside from imported database. Domain structure (`l1_settlement_data` + `l1_to_l2_deposits_data`) is consistent across all OP Stack chains. Goldsky chains additionally have `blobs` domain on transactions; Optimism Flipside does not (Flipside doesn't expose blob transaction fields for Optimism).

---

## L1 Fee Handling -- OP Stack vs Arbitrum/Linea Comparison

Optimism is the **canonical case** for OP Stack L1 fee handling:

| Chain | Architecture | `tx_fee` Meaning | `l1_fee` at Gold | Total Cost |
|-------|-------------|-----------------|-----------------|------------|
| **Optimism** (OP Stack) | Separate L1 fee | L2 execution only | **Populated** (from receipt) | `tx_fee + l1_fee` |
| Arbitrum (Nitro) | Embedded L1 cost | L2 + L1 combined | NULL | `tx_fee` |
| Linea (ZK) | Embedded in gas price | L2 + L1 combined | NULL | `tx_fee` |

Flipside provides all 9 L1 settlement fields for Optimism. The cross-chain query pattern `tx_fee + COALESCE(additional_chain_metadata:l1_settlement_data:l1_fee::float, 0)` gives correct totals for all architectures.

### Legacy `fact_optimism_l1_data_cost.sql` -- Superseded

Legacy model queries Ethereum L1 txns to 6 batch poster contracts. Nextgen has per-tx `l1_fee` natively from receipts. **Improvement over legacy** (per-tx precision vs aggregate approximation).

---

## Genesis Stablecoin Transfers

Optimism has a unique **genesis transfer** pattern (similar to Ethereum's genesis tack-ins):

| Token | Contract | Decimals |
|-------|----------|----------|
| DAI | `0xda10009cbd5d07dd0cecc66161fc93d7c9000da1` | 18 |
| USDC.e | `0x7f5c764cbc14f9669b88837ca1490cca17c31607` | 6 |
| USDT | `0x94b008aa00579c1307b0ef2c499ad98a8ce58e58` | 6 |
| sUSD | `0x8c6f28f2f1a3c87f0f938b96d27520d9751ec8d9` | 18 |

- **~178,916 synthetic Transfer events** at mainnet launch (2021-11-11)
- RAW: Extract from landing JSON, type cast only
- Bronze: Schema-aligned with `bronze_optimism_events`, decoded structures packed in `additional_chain_metadata:decoded_event_data`
- Silver: UNION ALL with regular events (full refresh only)
- Gold: Passthrough from Silver

---

## Issues Found

| Sev | Issue | Details | Status |
|-----|-------|---------|--------|
| P2 (Doc) | Bronze blocks schema.yml has 11 phantom columns | `network`, `mix_hash`, `blob_gas_used`, `excess_blob_gas`, `difficulty`, `sha3_uncles`, `uncle_blocks`, `parent_beacon_block_root`, `withdrawals`, `withdrawals_root`, `total_difficulty` listed as top-level but packed into `additional_chain_metadata` in SQL. SQL outputs 27 columns; schema.yml documents 38. | Open |
| P2 (Doc) | Bronze blocks `additional_chain_metadata` description says "NULL" | Model packs `blobs` + `consensus` domains but schema.yml line says "NULL for Optimism - no chain-specific block fields". Should describe the 2-domain structure. | Open |
| P2 (Doc) | Gold blocks `additional_chain_metadata` description says "NULL" | Same issue -- VARIANT passes through from Bronze with data but description says NULL. | Open |
| P2 (Info) | Transactions hash field count inconsistency vs Base | Optimism hash has 18 fields; Base has 23. Optimism omits `l1_fee_scalar`, `l1_base_fee_scalar`, `l1_blob_base_fee`, `l1_blob_base_fee_scalar`, `mint`, `source_hash` from hash. Changes to these fields won't trigger incremental updates. Part of global hash audit (tracked in validation log). | Open |
| ~~P2 (Doc)~~ | Gold transactions `l1_fee` comment imprecision | **Resolved 2026-02-19**: `l1_fee` dropped as promoted column. Gold passes through `additional_chain_metadata` VARIANT. | Resolved |
| ~~P2 (Doc)~~ | Gold transactions schema.yml `l1_fee` description | **Resolved 2026-02-19**: Column removed from Gold schema. | Resolved |
| ~~P2 (Doc)~~ | 4 stale `override_decoded_log` references in schema.yml | **Resolved**: No override references remain in any model or schema.yml file. | Resolved |
| ~~P2 (Doc)~~ | Bronze transactions `additional_chain_metadata` schema.yml flat prefix | **Resolved**: Description now correctly documents domain structure. | Resolved |

---

## Verdict

**PASS.** Optimism is the canonical Flipside OP Stack L2 reference implementation. Clean architecture with proper `additional_chain_metadata` domain packing for both L1 settlement data (9 fields) and L1-to-L2 deposit data (4 fields). Genesis transfer models correctly use the VARIANT `decoded_event_data` domain (replacing old `override_decoded_log` columns). Bronze blocks correctly pack `blobs` + `consensus` domains matching the Base reference. All Gold models use `gold_columns()` macro with correct column counts (24/26/27/34). Only P2 documentation items remain: Bronze/Gold blocks schema.yml `additional_chain_metadata` descriptions say "NULL" but model packs real data, and Bronze blocks schema.yml has 11 phantom columns from the pre-refactor schema. No data gaps in core pipeline -- `l1_fee` is natively available from receipts (improvement over legacy's Ethereum L1 observation approach).
