# Chain Migration Validation Report: Codex

## Summary
- **Migration Date:** 2026-02-13 (initial), 2026-02-20 (re-validation)
- **Validator:** @claude_migration (re-validation)
- **Status:** PASS with findings (P1: 1 schema drift, P2: 3 informational)
- **Migration Type:** New chain onboarding (no legacy tables to migrate)
- **Provider:** Goldsky
- **Chain Type:** L2 (OP Stack, Ethereum DA)
- **Reference Chain:** Ink (Goldsky OP Stack)
- **Chain ID:** 81224

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Step 1.1: Legacy Model Inventory

8 legacy models found in `/models/staging/codex/`:

| Legacy Model | Macro Used | Upstream Source | Classification |
|---|---|---|---|
| `fact_codex_events.sql` | `clean_goldsky_events_v2('codex')` | Goldsky logs parquet | **Derivation** -- nextgen Gold events covers this |
| `fact_codex_traces.sql` | `clean_goldsky_transactions("codex")` | Goldsky transactions parquet | **Derivation** (note: traces model calls transactions macro -- copy-paste issue in legacy) |
| `fact_codex_transactions.sql` | `clean_goldsky_transactions("codex")` | Goldsky transactions parquet | **Derivation** -- nextgen Gold transactions covers this |
| `fact_codex_token_transfers.sql` | `token_transfer_events('codex')` | Goldsky logs (decoded Transfer events) | **Derivation** of events -- decoded events layer concern |
| `fact_codex_decoded_events.sql` | `decode_artemis_events("codex")` | Goldsky logs (decoded) | **Derivation** of events -- decoded events layer concern |
| `fact_codex_address_balances.sql` | `evm_address_balances("codex")` | traces + events | **Derivation** of traces/events |
| `fact_codex_address_credits.sql` | `evm_address_credits("codex")` | traces + events | **Derivation** of traces/events |
| `fact_codex_address_debits.sql` | `evm_address_debits("codex")` | traces + events | **Derivation** of traces/events |

### Step 1.2: Assessment

**No true data gaps.** All 8 legacy models are derivations of data already present in the nextgen Gold layer (events, transactions, traces). The specialty models (token_transfers, decoded_events, address_balances/credits/debits) depend on the decoded events layer, which is a downstream concern not part of the core pipeline.

Notable anomaly: `fact_codex_traces.sql` calls `clean_goldsky_transactions("codex")` (the transactions macro) rather than a traces macro. This appears to be a copy-paste bug in the legacy code. The nextgen traces pipeline properly uses traces-specific logic.

Also notable: `fact_codex_decoded_events.sql` config says `snowflake_warehouse="INK"` -- another copy-paste artifact from the Ink reference.

---

## Phase 2: RAW Layer Validation

### Step 2.1: Forbidden Pattern Scan

| Check | Result | Evidence |
|---|---|---|
| No `null::` padding in RAW | PASS | `grep -n "null::" raw/*.sql` -- 0 matches |
| No `LOWER()` in RAW | PASS | `grep -in "lower(" raw/*.sql` -- 0 matches |
| No computed columns in RAW | PASS | `grep -n "::date as\|* 1e9\|md5(\|concat_ws" raw/*.sql` -- 0 matches |

### Step 2.2: Goldsky Phantom Column Check

| Model | Phantom Columns Identified | Status |
|---|---|---|
| `raw_codex_blocks` | None detected. All columns map to standard Goldsky blocks parquet fields. | PASS |
| `raw_codex_transactions` | None detected. All 28 columns map to standard Goldsky transactions parquet fields including L1 fee fields. | PASS |
| `raw_codex_events` | None detected. All 10 columns map to standard Goldsky logs parquet fields. | PASS |
| `raw_codex_traces` | `reward_type` correctly removed (documented as phantom). `trace_id` included with comment noting Goldsky backfilled it. | PASS |

### Step 2.3: Cross-Provider RAW Comparison (Codex vs Ink)

| Model | Codex RAW Columns | Ink RAW Columns | Match? |
|---|---|---|---|
| Transactions | 30 cols (28 data + 2 audit) | 30 cols (28 data + 2 audit) | MATCH -- identical L1 fee fields, identical column order |
| Events | 12 cols (10 data + 2 audit) | 12 cols (10 data + 2 audit) | MATCH |
| Traces | 22 cols (20 data + 2 audit) | 22 cols (20 data + 2 audit) | MATCH -- both exclude `reward_type`, both include `trace_id` |
| Blocks | 23 cols (21 data + 2 audit) | (not compared -- Codex has same standard Goldsky fields) | N/A |

**RAW layer is a 1:1 structural match with Ink reference.**

---

## Phase 3: Bronze Layer Validation

### Step 3.1: Standard Transformation Checklist

| Check | Blocks | Transactions | Events | Traces |
|---|---|---|---|---|
| LOWER() on addresses | `lower(miner)` | `lower(transaction_hash)`, `lower(from_address)`, `lower(to_address)`, `lower(receipt_contract_address)` | `lower(transaction_hash)`, `lower(contract_address)` | `lower(transaction_hash)`, `lower(from_address)`, `lower(to_address)` |
| block_date computation | `block_timestamp::date` | `block_timestamp::date` | `block_timestamp::date` | `block_timestamp::date` |
| Chain metadata cross join | `chain = 'codex'` | `chain = 'codex'` | `chain = 'codex'` | `chain = 'codex'` |
| source_row_hash (md5) | Present (6 fields) | Present (21 fields) | Present (6 fields) | Present (8 fields) |
| source_unique_id | `id` column | `id` column | `id` column | `id` column |

All 5 standard transformations present in all 4 Bronze models. **PASS.**

### Step 3.2: additional_chain_metadata Deep Dive

| Bronze Model | Expression | Domains Packed |
|---|---|---|
| `bronze_codex_blocks` | `null::variant` | None (correct -- no chain-specific block fields for OP Stack L2) |
| `bronze_codex_transactions` | `object_construct_keep_null(...)` | **l1_settlement_data** (7 fields: l1_fee, l1_gas_used, l1_gas_price, l1_fee_scalar, l1_blob_base_fee, l1_blob_base_fee_scalar, l1_base_fee_scalar) + **blobs** (1 field: max_fee_per_blob_gas) |
| `bronze_codex_events` | `null::variant` | None (correct -- no chain-specific event fields) |
| `bronze_codex_traces` | `null::variant` | None (correct -- no chain-specific trace fields) |

#### L1 Settlement Data Verification (Bronze Transactions)

All 7 OP Stack L1 fee fields present in `l1_settlement_data`:

| Field | Source | Type |
|---|---|---|
| `l1_fee` | `ct.l1_fee_converted` (from `receipt_l1_fee`) | hex-converted |
| `l1_gas_used` | `ct.l1_gas_used_converted` (from `receipt_l1_gas_used`) | hex-converted |
| `l1_gas_price` | `ct.l1_gas_price_converted` (from `receipt_l1_gas_price`) | hex-converted |
| `l1_fee_scalar` | `ct.l1_fee_scalar_converted` (from `receipt_l1_fee_scalar`) | hex-converted |
| `l1_blob_base_fee` | `ct.l1_blob_base_fee_converted` (from `receipt_l1_blob_base_fee`) | hex-converted |
| `l1_blob_base_fee_scalar` | `ct.receipt_l1_blob_base_fee_scalar` (from RAW) | number(38,0) -- NOT hex-converted, passed through directly |
| `l1_base_fee_scalar` | `ct.receipt_l1_base_fee_scalar` (from RAW) | number(38,0) -- NOT hex-converted, passed through directly |

This matches the Ink reference exactly. The two scalar fields (`l1_blob_base_fee_scalar`, `l1_base_fee_scalar`) are already number(38,0) in RAW (not hex strings), so they skip hex conversion. **PASS.**

#### additional_chain_metadata NOT in source_row_hash

Verified: Neither `additional_chain_metadata` nor its constituent VARIANT fields appear in any Bronze `md5(concat_ws(...))` expression. However, the individual L1 fee field values ARE included in the transactions source_row_hash (lines 178-184 of bronze_codex_transactions.sql), which is correct -- the source values should be hashed, not the packed VARIANT. **PASS.**

### Step 3.3: Stale Override Columns

```
grep -rn "has_override|override_event_type|override_decoded_log" nextgen_dbt/models/chains/evm/codex/
```

**0 matches.** No stale override columns anywhere in Codex nextgen models. **PASS.**

### Step 3.4: Unique Key Validation

| Model | unique_key | Expected Convention | Match? |
|---|---|---|---|
| `bronze_codex_blocks` | `"block_number"` | blocks = block_number | PASS |
| `bronze_codex_transactions` | `"transaction_hash"` | txns = transaction_hash | PASS |
| `bronze_codex_events` | `["transaction_hash", "event_index"]` | events = [tx_hash, event_index] | PASS |
| `bronze_codex_traces` | `["transaction_hash", "trace_index"]` | traces = [tx_hash, trace_index] | PASS |

---

## Phase 4: Silver Layer Validation

### Step 4.1: Silver Status

| Model | Status | Evidence |
|---|---|---|
| `silver_codex_blocks` | **DEPRECATED** (`enabled: false`) | `{{ config(enabled=false) }}` -- Gold reads from Bronze |
| `silver_codex_transactions` | **DEPRECATED** (`enabled: false`) | `{{ config(enabled=false) }}` -- Gold reads from Bronze |
| `silver_codex_events` | **ACTIVE** | Enriches with `tx_from_address`, `tx_to_address`, `origin_function_signature`, `tx_succeeded` via LEFT JOIN to `bronze_codex_transactions` |
| `silver_codex_traces` | **ACTIVE** | Enriches with `tx_from_address`, `tx_to_address`, `origin_function_signature`, `tx_succeeded` via LEFT JOIN to `bronze_codex_transactions` |

This matches the expected pattern for Goldsky OP Stack chains (events/traces need tx address enrichment; blocks/transactions don't need Silver). **PASS.**

### Step 4.2: additional_chain_metadata Passthrough

| Silver Model | Passes Through? | Evidence |
|---|---|---|
| `silver_codex_events` | YES | Line 70: `e.additional_chain_metadata` (passed from Bronze) |
| `silver_codex_traces` | YES | Line 76: `t.additional_chain_metadata` (passed from Bronze) |

**PASS.**

### Step 4.3: Silver Hash Chaining

Both active Silver models (events, traces) properly chain from the Bronze hash:

```sql
md5(concat_ws('|',
    e.source_row_hash,  -- Existing Bronze hash
    coalesce(lower(t.to_address), ''),
    coalesce(lower(t.from_address), ''),
    coalesce(t.origin_function_signature, ''),
    coalesce(t.tx_succeeded::varchar, '')
)) as source_row_hash
```

The Silver hash wraps the Bronze hash plus the enriched fields. This ensures downstream change detection captures both Bronze changes and Silver enrichment changes. **PASS.**

---

## Phase 5: Gold Layer Validation

### Step 5.1: Configuration Check

| Model | materialized | cluster_by | warehouse | database | schema |
|---|---|---|---|---|---|
| `gold_codex_blocks` | incremental | `["block_date"]` | NEXTGEN_CODEX_SMALL | GOLD | CODEX |
| `gold_codex_transactions` | incremental | `["block_date"]` | NEXTGEN_CODEX_SMALL | GOLD | CODEX |
| `gold_codex_events` | incremental | `["block_date"]` | NEXTGEN_CODEX_SMALL | GOLD | CODEX |
| `gold_codex_traces` | incremental | `["block_date"]` | NEXTGEN_CODEX_SMALL | GOLD | CODEX |

All correct. Chain-specific warehouse (NEXTGEN_CODEX_SMALL/XL). **PASS.**

### Step 5.2: Gold Transactions -- l1_fee / additional_chain_metadata

**Finding:** Gold transactions uses `{{ gold_columns('evm', 'transactions') }}` macro, which expands to a 24-column list including `additional_chain_metadata` (the full VARIANT passthrough). Per `l1_fee_gold_schema_analysis.md`, the `l1_fee` top-level column was intentionally replaced by `additional_chain_metadata` on 2026-02-19 across all 22 chains. L1 fee data is still accessible via `additional_chain_metadata:l1_settlement_data:l1_fee::float`.

However, the **Gold transactions schema.yml still documents `l1_fee` instead of `additional_chain_metadata`** for both Codex and Ink. This is a schema.yml drift issue (see P1 finding below).

### Step 5.3: additional_chain_metadata Passthrough in Gold

| Gold Model | Source Layer | Passes Through? | Evidence |
|---|---|---|---|
| `gold_codex_blocks` | Bronze (direct) | YES | Line 72: `additional_chain_metadata` (from Bronze) |
| `gold_codex_transactions` | Bronze (direct) | YES | Via `gold_columns('evm', 'transactions')` macro which includes `additional_chain_metadata` |
| `gold_codex_events` | Silver | YES | Via `gold_columns('evm', 'events')` macro which includes `additional_chain_metadata` |
| `gold_codex_traces` | Silver | YES | Via `gold_columns('evm', 'traces')` macro which includes `additional_chain_metadata` |

**PASS.**

### Step 5.4: Stale Columns in Gold

No stale columns found. No `has_override`, no `override_event_type`, no `override_decoded_log`. **PASS.**

### Step 5.5: Gold Transactions Column Schema Match

The `gold_schema('evm', 'transactions')` macro produces 24 columns:

```
block_number, block_timestamp, block_date, transaction_hash, from_address,
to_address, origin_function_signature, value, tx_fee, tx_succeeded,
gas_used, effective_gas_price, transaction_index, chain, artemis_chain_id,
tx_type, gas_price, max_fee_per_gas, max_priority_fee_per_gas, value_precise_raw,
additional_chain_metadata, input_data, ingested_at, source_row_hash
```

All 24 columns are available in `bronze_codex_transactions` (the source CTE). **PASS.**

---

## Phase 6: Schema.yml Validation

### Step 6.1: All 4 Layers Have schema.yml

| Layer | File | Exists? |
|---|---|---|
| RAW | `raw/schema.yml` | YES (343 lines) |
| Bronze | `bronze/schema.yml` | YES (453 lines) |
| Silver | `silver/schema.yml` | YES (242 lines) |
| Gold | `gold/schema.yml` | YES (491 lines) |

**PASS.**

### Step 6.2: additional_chain_metadata Documented

| Layer | Blocks | Transactions | Events | Traces |
|---|---|---|---|---|
| RAW | N/A (not in RAW) | N/A (not in RAW) | N/A (not in RAW) | N/A (not in RAW) |
| Bronze | YES | YES (with domain details) | YES | YES |
| Silver | N/A (disabled) | N/A (disabled) | YES | YES |
| Gold | YES | **NO -- documents `l1_fee` instead** (P1) | YES | YES |

### Step 6.3: Test Definitions

| Layer | Tests Defined |
|---|---|
| RAW | `unique_combination_of_columns` (blocks: block_number; txns: transaction_hash; events: [tx_hash, log_index]; traces: [tx_hash, id]); `not_null` on primary keys and block_timestamp |
| Bronze | `equal_rowcount` vs RAW; `timestamp_range_match` vs RAW; `not_null` on block_number (blocks) |
| Silver | `timestamp_range_match` vs Bronze; `relationships` (tx_hash -> bronze_transactions) |
| Gold | `equal_rowcount` vs upstream (Bronze for blocks/txns, Silver for events/traces); `relationships` (FK to upstream); `compare_to_legacy` (transactions, events) |

**PASS** -- comprehensive test coverage across all layers.

---

## Phase 7: Project Config + Seeds

### dbt_project.yml

```yaml
codex:
  goldsky:
    raw:
      +database: RAW
      +schema: CODEX
      +materialized: incremental
    bronze:
      +database: BRONZE
      +schema: CODEX
      +materialized: incremental
    silver:
      +database: SILVER
      +schema: CODEX
      +materialized: incremental
    gold:
      +database: GOLD
      +schema: CODEX
      +materialized: incremental
```

All 4 layers configured. **PASS.**

### evm_chains var

```yaml
- name: "codex"
  model_ref: "gold_codex"
  enabled: true
  fact_types: ["blocks", "events", "transactions", "traces"]
```

All 4 fact types enabled. **PASS.**

### chains_seed.csv

```
codex,evm,eip155,81224,eip155:81224,ETH,18,layer-2,smart-contracts,codex,,ETH,18,ethereum,1,op-stack,ethereum,Codex,https://codexscan.io,TRUE,TRUE,FALSE,FALSE,TRUE,claude_migration
```

| Field | Value | Correct? |
|---|---|---|
| chain | codex | YES |
| vm_type | evm | YES |
| chain_id_number | 81224 | YES |
| chain_type | layer-2 | YES |
| tech_stack | op-stack | YES |
| da_layer | ethereum | YES |
| settlement_chain_id | 1 | YES (Ethereum mainnet) |
| is_active | TRUE | YES |

**PASS.**

### protocol_contracts_seed.csv

No Codex entries found. Expected for a new chain onboarding -- no protocol contracts identified yet. **N/A.**

### codex_sources.yml (RAW layer)

```yaml
sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    tables:
      - name: raw_codex_blocks_parquet
      - name: raw_codex_transactions_parquet
      - name: raw_codex_logs_parquet
      - name: raw_codex_traces_parquet
```

All 4 parquet sources defined. **PASS.**

Note: The legacy `__codex__sources.yml` in `/models/staging/codex/` only has 3 sources (traces, logs, transactions -- missing blocks). This is a legacy anomaly, not a nextgen issue.

---

## Phase 8: Cross-Chain Consistency (Codex vs Ink Reference)

### Step 8.1: Bronze Transaction Column Comparison

Both Codex and Ink Bronze transactions produce identical column sets (29 columns):

| Column Group | Codex | Ink | Match? |
|---|---|---|---|
| Core (block_number through input_data) | 16 cols | 16 cols | MATCH |
| Gas fields (gas_price through cumulative_gas_used) | 5 cols | 5 cols | MATCH |
| Receipt/source (receipt_contract_address, source_unique_id) | 2 cols | 2 cols | MATCH |
| additional_chain_metadata (VARIANT) | 1 col | 1 col | MATCH |
| Chain metadata (artemis_chain_id, chain, vm_type, source_system) | 4 cols | 4 cols | MATCH (only chain filter differs: 'codex' vs 'ink') |
| Pipeline metadata (ingested_at, updated_at, source_row_hash) | 3 cols | 3 cols | MATCH |

### Step 8.2: additional_chain_metadata Packing Comparison

| Domain | Codex | Ink | Match? |
|---|---|---|---|
| `l1_settlement_data` | 7 fields (l1_fee, l1_gas_used, l1_gas_price, l1_fee_scalar, l1_blob_base_fee, l1_blob_base_fee_scalar, l1_base_fee_scalar) | 7 fields (identical) | MATCH |
| `blobs` | 1 field (max_fee_per_blob_gas) | 1 field (identical) | MATCH |

### Step 8.3: RAW Traces -- trace_id Handling

Both Codex and Ink RAW traces:
- Include `trace_id` column (backfilled by Goldsky)
- Use `trace_id` as the `unique_key` in config
- Have comments documenting the backfill history

**Codex is a 1:1 structural match with the Ink reference chain across all 4 layers.**

---

## Issues Found

### P1: Gold Transactions schema.yml -- `l1_fee` vs `additional_chain_metadata` Drift

**Severity:** P1 (documentation accuracy -- could cause confusion for consumers)

**Description:** The Gold transactions schema.yml documents `l1_fee` (float) as column 21 of the 24-column schema. However, the actual model output (via `gold_columns('evm', 'transactions')` macro) produces `additional_chain_metadata` (variant) at that position. The `l1_fee` column was replaced by `additional_chain_metadata` on 2026-02-19 per `l1_fee_gold_schema_analysis.md`, but the schema.yml was not updated.

**Impact:** Downstream consumers reading schema.yml will expect `l1_fee` as a float column but will get `additional_chain_metadata` as a VARIANT. Not a compilation or runtime issue (schema.yml is documentation only), but creates incorrect expectations.

**Evidence:**
- `gold_schema.sql` line 39: `'additional_chain_metadata'` (position 21 in the list)
- Gold transactions schema.yml: `- name: l1_fee` (should be `- name: additional_chain_metadata`)
- `l1_fee_gold_schema_analysis.md` confirms the change was intentional

**Note:** This issue affects all 22 chains, not just Codex. The Ink reference chain has the same drift.

### P1: RAW Traces schema.yml -- `trace_id` Column and Unique Key Mismatch

**Severity:** P1 (test mismatch -- schema.yml test would use wrong unique key)

**Description:** The RAW traces SQL model uses `trace_id` as its `unique_key` (config line 9) and extracts `trace_id` as a column (line 51). However, the RAW traces schema.yml:
1. Does NOT document `trace_id` as a column (line 279 says "REMOVED: trace_id is a phantom column")
2. Uses `[transaction_hash, id]` as the test combination (line 214-215) instead of `[trace_id]`

The SQL was updated after Goldsky backfilled `trace_id` (see comment lines 3-5), but the schema.yml was not updated to match.

**Impact:** The schema.yml uniqueness test (`dbt_utils.unique_combination_of_columns: [transaction_hash, id]`) tests a different grain than the model's actual unique_key (`trace_id`). If `trace_id` has duplicates but `(transaction_hash, id)` doesn't, the test would pass while the model would have merge conflicts. Conversely, if `(transaction_hash, id)` has duplicates, the test fails but the model might be fine (since it uses `trace_id`).

**Evidence:**
- `raw_codex_traces.sql` line 9: `unique_key=["trace_id"]`
- `raw_codex_traces.sql` line 51: `parquet_raw:trace_id::varchar(16777216) as trace_id`
- `raw/schema.yml` line 213-215: test uses `[transaction_hash, id]`
- `raw/schema.yml` line 279: "REMOVED: trace_id is a phantom column"

### P2 (Info): No True Data Gaps

All 8 legacy models are derivations of data already in Gold. The specialty models (token_transfers, decoded_events, address_balances/credits/debits) will be served by the decoded events layer, which is a downstream concern. No genesis data, no early stitching needed.

### P2 (Info): Legacy Code Anomalies

Two copy-paste artifacts in the legacy staging directory:
1. `fact_codex_traces.sql` calls `clean_goldsky_transactions("codex")` instead of a traces macro
2. `fact_codex_decoded_events.sql` uses `snowflake_warehouse="INK"` instead of `"CODEX"`

These are legacy bugs that do not affect the nextgen pipeline.

### P2 (Info): No Protocol Contracts in Seed

No Codex entries in `protocol_contracts_seed.csv`. Expected for initial migration of a new chain. Key contract addresses should be added as protocol-specific models are developed.

---

## Cross-Layer Data Flow Summary

```
LANDING_DATABASE.PROD_LANDING
  raw_codex_blocks_parquet    --> RAW.CODEX.fact_blocks      --> BRONZE.CODEX.fact_blocks      --> GOLD.CODEX.fact_blocks
  raw_codex_transactions_parquet --> RAW.CODEX.fact_transactions --> BRONZE.CODEX.fact_transactions --> GOLD.CODEX.fact_transactions
  raw_codex_logs_parquet      --> RAW.CODEX.fact_events       --> BRONZE.CODEX.fact_events       --> SILVER.CODEX.fact_events  --> GOLD.CODEX.fact_events
  raw_codex_traces_parquet    --> RAW.CODEX.fact_traces       --> BRONZE.CODEX.fact_traces       --> SILVER.CODEX.fact_traces  --> GOLD.CODEX.fact_traces

  Silver blocks/transactions: DEPRECATED (enabled: false)
  Silver events/traces: ACTIVE (tx address enrichment via LEFT JOIN)
```

---

## Validation Checklist Summary

| # | Check | Status | Notes |
|---|---|---|---|
| 1 | Legacy inventory complete | PASS | 8 models, all derivations |
| 2 | No true data gaps | PASS | All derivable from Gold |
| 3 | RAW: No NULL padding | PASS | 0 matches |
| 4 | RAW: No LOWER() | PASS | 0 matches |
| 5 | RAW: No computed columns | PASS | 0 matches |
| 6 | RAW: No phantom columns | PASS | reward_type removed, trace_id restored |
| 7 | RAW: Matches Ink reference | PASS | 1:1 structural match |
| 8 | Bronze: LOWER() on addresses | PASS | All 4 models |
| 9 | Bronze: block_date computation | PASS | All 4 models |
| 10 | Bronze: chain metadata cross join | PASS | `chain = 'codex'` |
| 11 | Bronze: source_row_hash (md5) | PASS | All 4 models |
| 12 | Bronze: source_unique_id | PASS | All 4 models |
| 13 | Bronze: additional_chain_metadata correct | PASS | txns: l1_settlement_data + blobs; others: null::variant |
| 14 | Bronze: additional_chain_metadata NOT in hash | PASS | Individual fields hashed, not VARIANT |
| 15 | Bronze: No stale override columns | PASS | 0 matches |
| 16 | Bronze: Unique keys correct | PASS | blocks/txns/events/traces all match convention |
| 17 | Silver: blocks/txns deprecated | PASS | enabled: false |
| 18 | Silver: events/traces active with tx enrichment | PASS | LEFT JOIN to bronze_transactions |
| 19 | Silver: additional_chain_metadata passthrough | PASS | Both active models |
| 20 | Silver: Hash chaining from Bronze | PASS | md5(bronze_hash + enriched fields) |
| 21 | Gold: Configuration correct | PASS | All incremental, cluster_by block_date, GOLD/CODEX |
| 22 | Gold: additional_chain_metadata passthrough | PASS | All 4 models |
| 23 | Gold: No stale columns | PASS | No overrides, no stale refs |
| 24 | Gold: Column schema matches gold_columns macro | PASS | 24 cols (txns), 27 cols (events), 34 cols (traces), 41 cols (blocks) |
| 25 | Gold: Upstream refs correct | PASS | blocks/txns from Bronze, events/traces from Silver |
| 26 | Schema.yml: All 4 layers exist | PASS | |
| 27 | Schema.yml: additional_chain_metadata documented | **PARTIAL** | Gold txns documents `l1_fee` instead (P1) |
| 28 | Schema.yml: Tests defined | PASS | Comprehensive across all layers |
| 29 | dbt_project.yml: 4 layers configured | PASS | RAW/BRONZE/SILVER/GOLD with correct database/schema |
| 30 | evm_chains var: codex entry | PASS | enabled: true, all 4 fact_types |
| 31 | chains_seed: codex entry | PASS | chain_id=81224, layer-2, op-stack, ethereum DA |
| 32 | codex_sources.yml: 4 sources | PASS | blocks/transactions/logs/traces parquet |
| 33 | Cross-chain: matches Ink reference | PASS | 1:1 structural match across all layers |
| 34 | RAW traces: trace_id schema.yml sync | **FAIL** | Schema.yml says removed but SQL has it (P1) |

**Result: 32/34 PASS, 2 P1 documentation/schema drift issues, 3 P2 informational items.**

---

## Recommendations

1. **[P1] Update Gold transactions schema.yml** across all 22 chains: replace `l1_fee` (float) with `additional_chain_metadata` (variant). This is a global schema.yml update, not specific to Codex.

2. **[P1] Update RAW traces schema.yml** for Codex (and likely other Goldsky chains): add `trace_id` column documentation and update the unique combination test to `[trace_id]` to match the SQL unique_key.

3. **[Future] Add protocol contracts** to `protocol_contracts_seed.csv` as protocol-specific models are developed for Codex.

4. **[Future] Verify Goldsky data availability** -- once Goldsky begins ingesting Codex data:
   ```bash
   cd ~/dbt/nextgen_dbt && dbt compile -s models/chains/evm/codex/
   dbt run -s chains.evm.codex --vars '{"test_mode": true}'
   ```

5. **[Future] Verify block_timestamp format** -- if Codex parquet provides epoch integers instead of timestamp_ntz, update RAW block_timestamp cast to `to_timestamp(parquet_raw:block_timestamp::number)::timestamp_ntz`.
