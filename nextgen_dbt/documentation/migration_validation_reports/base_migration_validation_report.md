# Base Chain NextGen Migration Validation Report

**Chain:** Base (OP Stack L2)
**Provider:** Flipside
**Reference Chain:** Optimism (Flipside OP Stack canonical reference)
**Validation Date:** 2026-03-03 (re-validated post-refactor; previous P1 domain naming issue resolved)
**Validator:** Claude Code (static analysis only, no Snowflake queries)
**Status:** PASS (0 P0, 0 P1, 3 P2 informational)

---

## Phase Results

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 0 | Orientation | PASS | Flipside L2 OP Stack, 4 layers (RAW/Bronze/Silver/Gold), all 4 fact types |
| 1 | Legacy Completeness & Data Gaps | PASS | ~48 staging + ~19 projects legacy models traced -- all derivations, no true data gaps |
| 2 | RAW Layer | PASS | No forbidden patterns (`null::`, `lower()`, `::date as`, `md5`) |
| 3 | Bronze Layer | PASS | `additional_chain_metadata` domain names now correct (`l1_settlement_data`, `l1_to_l2_deposits_data`) |
| 4 | Silver Layer | PASS | All 4 deprecated (`enabled=false`), Gold reads from Bronze |
| 5 | Gold Layer | PASS | 24-column transactions via `gold_columns()`, correct config |
| 6 | Schema.yml | PASS | All 4 layers documented, tests present |
| 7 | Project Config | PASS | `evm_chains_config.sql` entry correct, seeds correct |
| 8 | Cross-Chain | PASS | Domain names now consistent with Optimism reference |

---

## Phase 0: Orientation

- **Provider:** Flipside
- **Chain type:** L2 (OP Stack), settles on Ethereum (chain_id 1)
- **tech_stack:** `op-stack`
- **Silver status:** All 4 deprecated (`enabled=false`)
- **Special patterns:** No genesis tack-ins (unlike Optimism which has genesis stablecoin transfers). No special UNION patterns. Straightforward RAW->Bronze->Gold pipeline.
- **Model count:** 16 SQL models + 5 YAML files across 4 layers

---

## Phase 1: Legacy Completeness & Data Gap Assessment

**Status:** PASS

### Legacy Model Inventory

Legacy models exist at `models/staging/base/` (48 SQL files) and `models/projects/base/` (19 SQL files):

**Staging (~48 models):**
- Core fact tables: `fact_base_events`, `fact_base_transactions_v2`, `fact_base_decoded_events`
- Token/stablecoin transfers: `fact_base_token_transfers`, `fact_base_stablecoin_transfers`, `fact_base_native_token_transfers`, `fact_base_p2p_*` (5 models)
- Balance models: `fact_base_address_balances*`, `fact_base_daily_balances`, `dim_base_current_balances` (6 models)
- Bridge models: `fact_base_bridge_*`, `fact_base_l1_bridge_transfers`, `fact_base_l2_bridge_transfers`, `fact_base_l1_data_cost` (7 models)
- Analytics: `fact_base_contracts`, `fact_base_nft_trading_volume`, `fact_base_daily_dex_volumes`, `fact_base_rolling_active_addresses`, `fact_base_daily_sleep`, `fact_base_first_funding`
- Wallet dimensions: `dim_base_wallet_v2`, `dim_base_wallets_*` (6 models)
- Stablecoin metrics: `fact_base_stablecoin_metrics_*`, `fact_base_stablecoin_contracts`, `fact_base_stablecoin_fees`, `fact_base_stablecoin_balances` (6 models)

**Projects (~19 models):**
- Core metrics: `ez_base_metrics`, `ez_base_metrics_by_*` (7 models), `ez_base_retention`
- Raw/balance: `ez_base_balances`, `ez_base_address_balances_by_token`, `ez_base_stablecoin_balances`
- Bridge/transfer: `ez_base_bridge_transfers`, `ez_base_stablecoin_transfers`
- Address: `ez_base_address`, `ez_base_stablecoin_metrics_by_*` (2 models)
- Adjusted metrics: `ez_base_adjusted_dau`, `ez_base_avg_tx_value`

### Source Tracing

All legacy models ultimately trace to:

| Legacy Source | What It Really Is | Nextgen Equivalent |
|---------------|-------------------|-------------------|
| `source('BASE_FLIPSIDE', 'fact_event_logs')` | Raw event logs | `GOLD.BASE.FACT_EVENTS` |
| `source('BASE_FLIPSIDE', 'fact_transactions')` | Raw transactions | `GOLD.BASE.FACT_TRANSACTIONS` |
| `source('BASE_FLIPSIDE', 'ez_decoded_event_logs')` | Decoded event logs | Gold events + ABI decode |
| `source('BASE_FLIPSIDE', 'ez_native_transfers')` | Filtered traces (value > 0) | `GOLD.BASE.FACT_TRACES` |
| `source('BASE_FLIPSIDE', 'ez_token_transfers')` | Decoded Transfer events | Gold events + Transfer decode |
| `ref('fact_ethereum_transactions_v2')` | Cross-chain L1 observation | External (L1 data cost) |
| Hardcoded VALUES / seeds | External/manual data | Seed CSVs |

### Conclusion: No true data gaps

Every legacy model is a derivation of data already captured in the nextgen Gold layer. No genesis tack-ins, no pre-provider data. The `fact_base_l1_data_cost.sql` model (which observes Ethereum L1 batch poster contracts `0xFf00...8453` and `0x5631...18A0`) is **superseded** by nextgen's per-tx `l1_fee` field from OP Stack receipts -- an improvement from aggregate daily to per-transaction precision.

### Dependency chain for metrics parity

```
Gold events/traces/transactions (COMPLETE)
  |-> Decoded events layer (PLANNED -- blocked on unified layer fix)
       |-> Token transfers (stablecoin, ERC-20, native)
       |-> Bridge events (L1/L2 bridge transfers)
       |-> DEX swap events
       |-> NFT trading volume
       |-> Contract creation events
            |-> Analytics/metrics layer
                 |-> ez_base_metrics (master)
                 |-> Stablecoin metrics
                 |-> Balance models
                 |-> All other ez_* models
```

The bottleneck for metrics parity is the **decoded events layer**, not the core pipeline.

---

## Phase 2: RAW Layer Validation

**Status:** PASS

### Forbidden Pattern Scan

| Pattern | Description | Found in RAW? | Verdict |
|---------|-------------|---------------|---------|
| `null::` (NULL padding) | NULL padding forbidden in RAW | NO | PASS |
| `lower(` | Address normalization forbidden in RAW | NO | PASS |
| `md5(` or `concat_ws` | Row hashing forbidden in RAW | NO | PASS |
| `::date as` | Computed date columns forbidden in RAW | NO | PASS |
| `* 1e9` | Gas conversion forbidden in RAW | NO | PASS |

RAW models are clean 1:1 copies of the Flipside source with only explicit type casting (`::number`, `::varchar`, `::float`, `::boolean`, `::variant`, `::timestamp_ntz`). The only transformations are `current_timestamp::timestamp_ntz` audit timestamps, which are standard.

### Source Configuration

Source file: `raw/base_sources.yml`

| Field | Value | Correct? |
|-------|-------|----------|
| Source name | `BASE_FLIPSIDE` | YES |
| Database | `base_flipside` | YES |
| Schema | `core` | YES |
| Table: events | `fact_event_logs` | YES |
| Table: transactions | `fact_transactions` | YES |
| Table: traces | `fact_traces` | YES |
| Table: blocks | `fact_blocks` | YES |

### RAW Column Counts

| Model | Columns (excl. audit) | Audit Cols | Total |
|-------|----------------------|-----------|-------|
| raw_base_blocks | 25 | 2 (ingested_at, updated_at) | 27 |
| raw_base_transactions | 40 | 2 | 42 |
| raw_base_events | 18 | 2 | 20 |
| raw_base_traces | 25 | 2 | 27 |

### Cross-Provider RAW Comparison (Base vs Optimism -- both Flipside)

RAW transactions column comparison:

| Column | Base | Optimism | Notes |
|--------|------|----------|-------|
| Core fields (block_number through origin_function_signature) | YES | YES | Identical |
| value, value_precise_raw, value_precise | YES | YES | |
| tx_fee, tx_fee_precise | YES | YES | |
| tx_succeeded, tx_type, nonce, tx_position, input_data | YES | YES | |
| gas_price, effective_gas_price | YES | YES | Both Flipside Gwei |
| gas_used, gas_limit, cumulative_gas_used | YES | YES | |
| max_fee_per_gas, max_priority_fee_per_gas | YES | YES | |
| l1_fee, l1_fee_precise_raw, l1_fee_precise | YES | YES | OP Stack L1 fees |
| l1_fee_scalar, l1_gas_used, l1_gas_price | YES | YES | Pre-Ecotone |
| l1_base_fee_scalar | YES | YES | Ecotone+ |
| l1_blob_base_fee, l1_blob_base_fee_scalar | YES | YES | Ecotone+ |
| mint, mint_precise_raw, mint_precise | YES | YES | OP Stack deposits |
| source_hash | YES | YES | OP Stack deposit origin |
| y_parity, access_list, r, s, v | YES | YES | Signature fields |
| fact_transactions_id | YES | YES | |

**Result:** RAW transactions schemas are identical between Base and Optimism. Both have the full set of OP Stack L1 fee fields + deposit fields + Ecotone fields. PASS.

---

## Phase 3: Bronze Layer Validation

**Status:** PASS (previous P1 domain naming issue resolved)

### Standard Transformation Checklist

| Pattern | Description | Found in Bronze? | Details |
|---------|-------------|------------------|---------|
| `lower(` | Address normalization | YES | All 4 models |
| `block_date` | Date computation | YES | `block_timestamp::date as block_date` |
| `gold_chains_metadata` | Chain metadata join | YES | `chain_assignment` CTE, `where chain = 'base' and is_current = true` |
| `md5(concat_ws` | Row hashing | YES | `source_row_hash` in all 4 models |
| `additional_chain_metadata` | VARIANT column | YES | All 4 models |
| `source_unique_id` | Source PK passthrough | YES | All 4 models |

Address normalization detail:
- **blocks**: `lower(rb.miner)`
- **transactions**: `lower(from_address)`, `lower(to_address)`
- **events**: `lower(e.contract_address)`, `lower(e.origin_from_address)`, `lower(e.origin_to_address)`
- **traces**: `lower(r.from_address)`, `lower(r.to_address)`, `lower(r.origin_from_address)`, `lower(r.origin_to_address)`

### Gas Price Conversion (Flipside Gwei to Wei)

**Status:** PASS

In `bronze_base_transactions.sql`:
- `gas_price * 1e9 as gas_price` (line 64)
- `effective_gas_price * 1e9 as effective_gas_price` (line 65)
- `max_fee_per_gas * 1e9 as max_fee_per_gas` (line 69)
- `max_priority_fee_per_gas * 1e9 as max_priority_fee_per_gas` (line 70)

Matches Optimism reference.

### Unique Key Validation

**Status:** PASS

| Model | Expected | Actual (SQL) | Actual (schema.yml) | Match? |
|-------|----------|-------------|---------------------|--------|
| blocks | `"block_number"` | `"block_number"` | `["block_number"]` | YES |
| transactions | `"transaction_hash"` | `"transaction_hash"` | `["transaction_hash"]` | YES |
| events | `["transaction_hash", "event_index"]` | `["transaction_hash", "event_index"]` | `["transaction_hash", "event_index"]` | YES |
| traces | `["transaction_hash", "trace_index"]` | `["transaction_hash", "trace_index"]` | `["transaction_hash", "trace_index"]` | YES |

### additional_chain_metadata Deep Dive

**Status:** PASS (~~P1 domain naming issue~~ RESOLVED)

#### Bronze Transactions

Domain names now match the Optimism reference and all other chains:

| Domain | Base | Optimism (reference) | Match? |
|--------|------|---------------------|--------|
| L1 fee data | `l1_settlement_data` | `l1_settlement_data` | YES |
| Deposit data | `l1_to_l2_deposits_data` | `l1_to_l2_deposits_data` | YES |

All 13 fields correctly packed (9 L1 settlement fields + 4 deposit fields):

```sql
object_construct_keep_null(
    'l1_settlement_data', object_construct_keep_null(
        'l1_fee', l1_fee,
        'l1_fee_precise_raw', l1_fee_precise_raw,
        'l1_fee_precise', l1_fee_precise,
        'l1_fee_scalar', l1_fee_scalar,
        'l1_gas_used', l1_gas_used,
        'l1_gas_price', l1_gas_price,
        'l1_base_fee_scalar', l1_base_fee_scalar,
        'l1_blob_base_fee', l1_blob_base_fee,
        'l1_blob_base_fee_scalar', l1_blob_base_fee_scalar
    ),
    'l1_to_l2_deposits_data', object_construct_keep_null(
        'mint', mint,
        'mint_precise_raw', mint_precise_raw,
        'mint_precise', mint_precise,
        'source_hash', source_hash
    )
)
```

#### Bronze Blocks

Base now uses a 2-domain structure matching Optimism:

| Domain | Base | Optimism | Match? |
|--------|------|----------|--------|
| `blobs` | blob_gas_used, excess_blob_gas | blob_gas_used, excess_blob_gas | YES |
| `consensus` | difficulty, mix_hash, sha3_uncles, uncle_blocks, parent_beacon_block_root, withdrawals, withdrawals_root | difficulty, total_difficulty, mix_hash, sha3_uncles, uncle_blocks, parent_beacon_block_root, withdrawals, withdrawals_root | YES (Base lacks total_difficulty — expected) |

Previous P2 issue (separate `beacon` domain) is resolved — beacon fields now inside `consensus`.

#### Bronze Events / Traces

Both Base and Optimism use `null::variant`. Correct.

### Stale Override Columns

**Status:** PASS

No references to `has_override`, `override_event_type`, or `override_decoded_log` found anywhere in the Base chain models.

### Hash Validation

`additional_chain_metadata` is NOT included in `source_row_hash`. The hash uses underlying L1 fee fields directly (`l1_fee`, `l1_gas_price`, `l1_gas_used`, `l1_fee_scalar`, `l1_base_fee_scalar`, `l1_blob_base_fee`, `l1_blob_base_fee_scalar`, `mint`, `source_hash`). Correct -- avoids serializing VARIANT.

Base transactions hash includes 23 fields (vs Optimism's ~19), making it more comprehensive for change detection. Not a bug — both approaches valid.

---

## Phase 4: Silver Layer Validation

**Status:** PASS

### Silver Status: All 4 Deprecated

| Model | `enabled=false` in SQL? | `enabled=false` in schema.yml? | Gold reads from? |
|-------|------------------------|-------------------------------|-----------------|
| silver_base_blocks | YES | YES | `bronze_base_blocks` |
| silver_base_transactions | YES | YES | `bronze_base_transactions` |
| silver_base_events | YES | YES | `bronze_base_events` |
| silver_base_traces | YES | YES | `bronze_base_traces` |

**Justification:** Flipside provider supplies transaction addresses directly in RAW (no need for Silver JOIN enrichment like Goldsky chains). No genesis data to UNION (unlike Optimism). All Silver models correctly contain only `select null as deprecated`.

---

## Phase 5: Gold Layer Validation

**Status:** PASS

### Configuration Check

| Config | Expected | gold_blocks | gold_txns | gold_events | gold_traces |
|--------|----------|-------------|-----------|-------------|-------------|
| materialized | `"incremental"` | YES | YES | YES | YES |
| incremental_strategy | `"merge"` | YES | YES | YES | YES |
| cluster_by | `["block_date"]` | YES | YES | YES | YES |
| database | `"GOLD"` | YES | YES | YES | YES |
| schema | `"BASE"` | YES | YES | YES | YES |

### Warehouse Sizing (updated 2026-03-03)

Warehouses sized based on source row count analysis:

| Fact Type | Source Rows | Incr WH | Burst WH |
|-----------|-------------|---------|----------|
| blocks | 42.9M | SMALL | XL |
| transactions | 5.8B | SMALL | XL |
| events | 21.7B | MEDIUM | 2XL |
| traces | 134.0B | MEDIUM | 3XL |

All layers (RAW, Bronze, Gold) share consistent sizing per fact type. Warehouse configs aligned (`snowflake_warehouse` matches prehook first arg).

### gold_columns() Macro Usage

All 4 Gold models use the standardized `gold_columns()` macro:

| Model | Macro Call | Column Count |
|-------|-----------|-------------|
| gold_base_blocks | `gold_columns('evm', 'blocks')` | 26 |
| gold_base_transactions | `gold_columns('evm', 'transactions')` | 24 |
| gold_base_events | `gold_columns('evm', 'events')` | 26 |
| gold_base_traces | `gold_columns('evm', 'traces')` | 33 |

### Gold Transactions -- 24-Column Schema

Verified via `gold_schema.sql`. The `gold_columns('evm', 'transactions')` macro outputs:

```
block_number, block_timestamp, block_date, transaction_hash,
from_address, to_address, origin_function_signature, value,
tx_fee, tx_succeeded, gas_used, effective_gas_price,
transaction_index, chain, artemis_chain_id,
tx_type, gas_price, max_fee_per_gas, max_priority_fee_per_gas, value_precise_raw,
additional_chain_metadata,    -- VARIANT passthrough (l1_settlement_data + l1_to_l2_deposits_data domains)
input_data,
ingested_at, source_row_hash
```

L1 fee accessible via `additional_chain_metadata:l1_settlement_data:l1_fee` — consistent with Optimism and all other chains.

### Gold Events / Traces / Blocks

All use `gold_columns()` macro. `additional_chain_metadata` passed through as VARIANT. Events and traces are `null::variant` for Base (no chain-specific metadata). Blocks pass through the 2-domain structure (blobs + consensus).

### Stale Columns

No stale columns found. No `has_override`, `override_event_type`, or `override_decoded_log` anywhere.

---

## Phase 6: Schema.yml Validation

**Status:** PASS

### File Existence

| Layer | File(s) | Present? |
|-------|---------|----------|
| RAW | `raw/schema.yml` + `raw/base_sources.yml` | YES |
| Bronze | `bronze/schema.yml` | YES |
| Silver | `silver/schema.yml` | YES |
| Gold | `gold/schema.yml` | YES |

### additional_chain_metadata Documentation

| Layer | Model | Documented? | Domain Names Correct? |
|-------|-------|------------|----------------------|
| RAW | N/A (no additional_chain_metadata in RAW) | N/A | N/A |
| Bronze | blocks | YES (`consensus`, `blobs`) | YES |
| Bronze | transactions | YES (`l1_settlement_data`, `l1_to_l2_deposits_data`) | YES |
| Bronze | events | YES ("NULL for Base") | YES |
| Bronze | traces | YES ("NULL for Base traces") | YES |
| Gold | blocks | YES | YES |
| Gold | transactions | YES (`l1_settlement_data`, `l1_to_l2_deposits_data`) | YES |
| Gold | events | YES ("NULL for Base") | YES |
| Gold | traces | YES ("NULL for Base traces") | YES |

### Test Definitions

Gold models include `dbt_utils.equal_rowcount` tests comparing Gold to Bronze:
- `gold_blocks_rowcount_matches_upstream` (vs `bronze_base_blocks`)
- `gold_transactions_rowcount_matches_upstream` (vs `bronze_base_transactions`)
- `gold_events_rowcount_matches_upstream` (vs `bronze_base_events`)
- `gold_traces_rowcount_matches_upstream` (vs `bronze_base_traces`)

Additional tests:
- `compare_to_legacy` for transactions (vs `fact_base_transactions_v2`) and events (vs `fact_base_events`)

---

## Phase 7: Project Config + Seeds

**Status:** PASS

### evm_chains_config.sql

Base entry:
```python
{'name': 'base', 'model_ref': 'gold_base', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']}
```

- `enabled: false` -- correct for newly added chain not yet activated in unified layer.
- `fact_types` includes all 4 types.

### dbt_project.yml

Base section:
```yaml
base:
  +group: base
  flipside:
    raw:
      +database: RAW
      +schema: BASE
      +materialized: view    # Note: overridden to incremental by model-level config
    bronze:
      +database: BRONZE
      +schema: BASE
      +materialized: incremental
    silver:
      +database: SILVER
      +schema: BASE
      +materialized: incremental
    gold:
      +database: GOLD
      +schema: BASE
      +materialized: incremental
```

Note: RAW `+materialized: view` at project level is overridden by model-level `materialized="incremental"` config. Model-level takes precedence; no functional impact.

### chains_seed.csv

| Field | Value | Correct? |
|-------|-------|----------|
| chain | `base` | YES |
| vm_type | `evm` | YES |
| chain_id_format | `eip155` | YES |
| chain_id_number | `8453` | YES |
| native_token_symbol | `ETH` | YES |
| chain_type | `layer-2` | YES |
| tech_stack | `op-stack` | YES |
| da_layer | `ethereum` | YES |
| settlement_chain_id | `1` | YES |
| is_stablecoin_supported | `TRUE` | YES |
| is_bam_supported | `TRUE` | YES |
| is_active | `TRUE` | YES |

### protocol_contracts_seed.csv

14 stablecoin token contracts found for Base. All correctly typed as `token/erc20/stablecoin`:

| Protocol | Symbol | Decimals |
|----------|--------|----------|
| circle | USDC | 6 |
| circle | EURC | 6 |
| dai | DAI | 18 |
| circle | USDC (bridged) | 6 |
| makerdao | USDS | 18 |
| inverse | DOLA | 18 |
| anzen | USDz | 18 |
| curve | crvUSD | 18 |
| coinbase | cgUSD | 6 |
| web3_dollar | USD3 | 18 |
| idrx | IDRX | 2 |
| wisdomtree | WTGXX | 18 |
| franklin_templeton | BENJI | 18 |
| janus_henderson | JTRSY | 6 |

---

## Phase 8: Cross-Chain Consistency (Base vs Optimism)

**Status:** PASS

### Bronze Transactions -- additional_chain_metadata Comparison

Both Base and Optimism are Flipside OP Stack L2s with identical underlying fields. Domain names are now consistent.

| Aspect | Base | Optimism (Reference) | Match? |
|--------|------|---------------------|--------|
| L1 fee domain name | `l1_settlement_data` | `l1_settlement_data` | YES |
| L1 fee fields | 9 fields (l1_fee through l1_blob_base_fee_scalar) | 9 identical fields | YES |
| Deposit domain name | `l1_to_l2_deposits_data` | `l1_to_l2_deposits_data` | YES |
| Deposit fields | 4 fields (mint, mint_precise_raw, mint_precise, source_hash) | 4 identical fields | YES |
| Gas price conversion | `* 1e9` for 4 fields | `* 1e9` for 4 fields | YES |
| Hash fields | 23 fields incl. L1 fee fields + mint + source_hash | ~19 fields (fewer) | See below |

**Hash field count difference:** Base includes `l1_fee_scalar`, `l1_base_fee_scalar`, `l1_blob_base_fee`, `l1_blob_base_fee_scalar`, `mint`, `source_hash` in hash that Optimism does not. This means Base's hash is more comprehensive for change detection. Not a bug -- both approaches are valid.

### Bronze Blocks -- additional_chain_metadata Comparison

| Aspect | Base | Optimism | Match? |
|--------|------|----------|--------|
| Domain count | 2 (blobs, consensus) | 2 (blobs, consensus) | YES |
| consensus fields | difficulty, mix_hash, sha3_uncles, uncle_blocks, parent_beacon_block_root, withdrawals, withdrawals_root | difficulty, total_difficulty, mix_hash, sha3_uncles, uncle_blocks, parent_beacon_block_root, withdrawals, withdrawals_root | YES (Base lacks total_difficulty — expected) |
| blobs fields | blob_gas_used, excess_blob_gas | blob_gas_used, excess_blob_gas | YES |

### RAW Schema Comparison (Base vs Optimism)

RAW transaction schemas are **identical** between Base and Optimism (both Flipside OP Stack). Same 40 data columns + 2 audit columns = 42 total.

RAW blocks: Base has 25 data columns, Optimism has 26 (Optimism has `total_difficulty` which Base lacks). Expected -- Base never reports total_difficulty.

RAW events: Identical 18-column schema.

RAW traces: Identical 25-column schema. Both lack `before_evm_transfers`/`after_evm_transfers` (Arbitrum-only).

---

## `additional_chain_metadata` Assessment

### Current State

| Fact Type | Domain Structure | Fields | Issue? |
|-----------|-----------------|--------|--------|
| Blocks | `blobs` + `consensus` | 9 fields total | None (matches Optimism 2-domain structure) |
| Transactions | `l1_settlement_data` + `l1_to_l2_deposits_data` | 13 fields total | None (matches convention) |
| Events | `null::variant` | None | None |
| Traces | `null::variant` | None | None |

---

## Silver Layer Status and Justification

All 4 Silver models are deprecated (`enabled=false`). This is correct for Flipside provider:

| Model | Status | Reason |
|-------|--------|--------|
| Blocks | Deprecated | No enrichment needed; Flipside provides all fields in RAW |
| Transactions | Deprecated | No genesis transactions (unlike Ethereum); no address enrichment needed (Flipside provides addresses in RAW) |
| Events | Deprecated | No genesis events (unlike Optimism which UNIONs 4 genesis stablecoin transfer models); Flipside provides tx addresses in RAW |
| Traces | Deprecated | No enrichment needed |

Contrast with Optimism: Silver events is ACTIVE there because it UNIONs ~178,916 genesis stablecoin transfer events. Base launched natively on OP Stack with no pre-existing token balances to migrate.

---

## Issues Found

| Sev | Issue | Details |
|-----|-------|---------|
| ~~P1~~ | ~~**`additional_chain_metadata` domain naming mismatch on transactions.**~~ **RESOLVED.** Base now uses `l1_settlement_data` / `l1_to_l2_deposits_data`, matching Optimism and all other chains. Cross-chain queries using `additional_chain_metadata:l1_settlement_data:l1_fee` now return correct values for Base. | Fixed |
| ~~P2~~ | ~~**Blocks `additional_chain_metadata` domain split.**~~ **RESOLVED.** Base now uses 2-domain structure (blobs + consensus) matching Optimism. Beacon fields (`parent_beacon_block_root`, `withdrawals`, `withdrawals_root`) inside `consensus`. | Fixed |
| P2 | **dbt_project.yml RAW materialization mismatch.** Project-level says `+materialized: view` but model SQL says `incremental`. Model-level takes precedence. Optimism uses `incremental` at project level. No functional impact. | Informational |
| P2 (Info) | **Hash field count difference.** Base transactions hash includes 23 fields vs Optimism's ~19. Base is more comprehensive. Not a bug. | Informational |
| P2 (Info) | **Base lacks `total_difficulty` in blocks.** Expected — Base never reports total_difficulty. Optimism has it. | Informational |

---

## Validation Checklist

| Phase | Description | Status |
|-------|-------------|--------|
| 0 | Orientation (provider, chain type, special patterns) | PASS |
| 1 | Legacy Completeness & Data Gaps (~67 legacy models, all derivations) | PASS |
| 2 | RAW Layer (forbidden patterns, source config) | PASS |
| 2 | RAW Cross-Provider Comparison (vs Optimism) | PASS |
| 3 | Bronze Standard Transformations (lower, block_date, hash, metadata) | PASS |
| 3 | Bronze Gas Price Conversion (`* 1e9`) | PASS |
| 3 | Bronze Unique Keys | PASS |
| 3 | Bronze `additional_chain_metadata` Domains | PASS |
| 3 | Stale Override Columns | PASS (none found) |
| 4 | Silver Layer (all deprecated) | PASS |
| 4 | Gold reads from Bronze (not Silver) | PASS |
| 5 | Gold Config (materialized, strategy, cluster_by, warehouse, pre_hook) | PASS |
| 5 | Gold Transactions 24-Column Schema | PASS |
| 5 | Gold `gold_columns()` Macro Usage | PASS |
| 6 | Schema.yml (all 4 layers) | PASS |
| 6 | Schema.yml `additional_chain_metadata` Documentation | PASS |
| 6 | Schema.yml Test Definitions | PASS |
| 7 | evm_chains_config.sql Entry | PASS |
| 7 | chains_seed.csv Entry | PASS |
| 7 | protocol_contracts_seed.csv (14 stablecoins) | PASS |
| 8 | Cross-Chain Bronze Transactions (vs Optimism) | PASS |
| 8 | Cross-Chain Bronze Blocks (vs Optimism) | PASS |
| 8 | Cross-Chain RAW Schema | PASS |

---

## Final Status: PASS

The Base chain nextgen dbt migration is architecturally correct with clean medallion layering, proper Bronze normalization, and the standardized Gold `gold_columns()` macro. All previous P1 issues have been resolved:

- **Domain naming:** `l1_settlement_data` / `l1_to_l2_deposits_data` now matches all other chains
- **Blocks domain split:** 2-domain structure (blobs + consensus) now matches Optimism
- **Warehouse sizing:** Updated per source row count analysis (traces 134.0B → MEDIUM/3XL, events 21.7B → MEDIUM/2XL)

All legacy models (~67 total) are derivations of data already in Gold. No true data gaps. No genesis tack-ins needed. The `fact_base_l1_data_cost.sql` legacy model is superseded by nextgen's per-tx `l1_fee` from OP Stack receipts. The bottleneck for metrics parity is the decoded events layer, not the core pipeline.
