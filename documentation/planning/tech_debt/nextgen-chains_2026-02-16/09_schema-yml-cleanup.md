# PR 09: Schema.yml for Unified Models + Comment Cleanup -- 🔧 IN PROGRESS

**Risk Level:** LOW (documentation and comments only — no SQL logic changes)
**Estimated Effort:** Small (2-3 hours)
**Files Modified:** 20 Raw model files (comment fix)
**Files Created:** 1 schema.yml
**Dependencies:** PR 01 (needs final column list for unified models)
**Blocks:** None
**Status:** 🔧 IN PROGRESS -- Part A (schema.yml): Not yet created. Part B (stale macro name): 19 of 20 files still reference `date_based_incremental_filter`. Part C (verbose comments): Not started.

---

## Context

Three documentation issues need addressing:
1. **Missing schema.yml** for the 4 unified EVM models (`models/chains/evm/all/`)
2. **Stale macro name** in 20 RAW model comments (references non-existent `date_based_incremental_filter`)
3. **Verbose phantom column comments** in 11 Bronze trace files (optional cleanup)

---

## Part A: Create schema.yml for Unified Models

**Create file:** `nextgen_dbt/models/chains/evm/all/schema.yml`

This file documents the 4 unified EVM fact tables and adds `equal_rowcount` tests.

```yaml
version: 2

models:
  - name: fact_evm_events
    description: >
      Cross-chain unified EVM event logs. Config-driven UNION ALL of all chain-level
      Gold event models. Chains defined in dbt_project.yml vars.evm_chains.
    config:
      materialized: incremental
      tags: ["evm_facts"]
    columns:
      - name: block_number
        description: Block number containing the event
        data_type: number(38,0)
      - name: block_timestamp
        description: UTC timestamp of the block
        data_type: timestamp_ntz(9)
      - name: block_date
        description: Date of the block (derived from block_timestamp at Bronze level)
        data_type: date
      - name: transaction_hash
        description: Hash of the parent transaction
        data_type: varchar
        tests:
          - not_null
      - name: transaction_index
        description: Position of the transaction within the block
        data_type: number(38,0)
      - name: event_index
        description: Position of the event within the transaction
        data_type: number(38,0)
        tests:
          - not_null
      - name: contract_address
        description: Address of the contract that emitted the event (lowercased)
        data_type: varchar
      - name: topics
        description: Array of indexed event parameters (topic_0 is event signature)
        data_type: array
      - name: topic_0
        description: Event signature hash (keccak256 of event name and parameter types)
        data_type: varchar
      - name: topic_1
        description: First indexed parameter (NULL if event has fewer than 1 indexed param)
        data_type: varchar
      - name: topic_2
        description: Second indexed parameter
        data_type: varchar
      - name: topic_3
        description: Third indexed parameter
        data_type: varchar
      - name: data
        description: ABI-encoded non-indexed event parameters
        data_type: varchar
      - name: event_removed
        description: Whether the event was removed due to chain reorganization
        data_type: boolean
      - name: origin_function_signature
        description: First 10 chars of transaction input_data (function selector). NULL for Goldsky/Dune.
        data_type: varchar
      - name: tx_succeeded
        description: Whether the parent transaction succeeded. NULL for Goldsky/Dune.
        data_type: boolean
      - name: topic_data
        description: Concatenated topic_1..topic_3 with 0x prefix stripped. NULL if all topics NULL.
        data_type: varchar
      - name: tx_from_address
        description: Transaction sender address (lowercased)
        data_type: varchar
      - name: tx_to_address
        description: Transaction recipient address (lowercased)
        data_type: varchar
      - name: additional_chain_metadata
        description: >
          VARIANT column for chain-specific data. NULL for most chains.
          Domains: decoded_event_data (Tempo TIP-20), l1_settlement_data, blobs,
          chain_specific_fees, eip7702_delegation_data, consensus.
        data_type: variant
      - name: artemis_chain_id
        description: Immutable Artemis chain identifier (PK component)
        data_type: varchar
        tests:
          - not_null
      - name: chain
        description: Human-readable chain name for filtering
        data_type: varchar
      - name: vm_type
        description: Virtual machine type (always 'evm' for EVM chains)
        data_type: varchar
      - name: source_system
        description: Data provider (flipside, goldsky, dune)
        data_type: varchar
      - name: ingested_at
        description: Timestamp when row was first ingested
        data_type: timestamp_ntz(9)
      - name: updated_at
        description: Timestamp of last update
        data_type: timestamp_ntz(9)
      - name: source_row_hash
        description: MD5 hash for incremental change detection
        data_type: varchar
      - name: _dbt_load_type
        description: >
          How the row was loaded: NEW_CHAIN, INCREMENTAL, FORCED_FULL, or FULL_REFRESH
        data_type: varchar

  - name: fact_evm_transactions
    description: >
      Cross-chain unified EVM transactions (slim 24-column schema).
      Extracts l1_fee from additional_chain_metadata for L2 economics.
    config:
      materialized: incremental
      tags: ["evm_facts"]
    columns:
      - name: transaction_hash
        description: Unique transaction hash (PK component)
        data_type: varchar
        tests:
          - not_null
      - name: artemis_chain_id
        description: Immutable Artemis chain identifier (PK component)
        data_type: varchar
        tests:
          - not_null
      - name: l1_fee
        description: >
          L1 settlement fee for L2 transactions (extracted from additional_chain_metadata).
          NULL for L1 chains.
        data_type: float

  - name: fact_evm_blocks
    description: >
      Cross-chain unified EVM blocks. Full passthrough of all 41 columns.
      NULL-padding applied for chain-specific fields (blob gas, withdrawals, etc.).
    config:
      materialized: incremental
      tags: ["evm_facts"]
    columns:
      - name: block_number
        description: Block number (PK component)
        data_type: number(38,0)
        tests:
          - not_null
      - name: artemis_chain_id
        description: Immutable Artemis chain identifier (PK component)
        data_type: varchar
        tests:
          - not_null

  - name: fact_evm_traces
    description: >
      Cross-chain unified EVM traces. Full passthrough of all 34 columns.
    config:
      materialized: incremental
      tags: ["evm_facts"]
    columns:
      - name: transaction_hash
        description: Transaction hash (PK component)
        data_type: varchar
        tests:
          - not_null
      - name: trace_index
        description: Trace index within transaction (PK component)
        data_type: number(38,0)
        tests:
          - not_null
      - name: artemis_chain_id
        description: Immutable Artemis chain identifier (PK component)
        data_type: varchar
        tests:
          - not_null
```

---

## Part B: Fix Stale Macro Name in RAW Comments (20 files)

**Issue:** 20 Goldsky RAW files reference a non-existent macro `date_based_incremental_filter` in a comment. The actual macro is `build_date_cte_filter`.

**BEFORE (line ~35-37 in each file):**
```sql
-- PERFORMANCE OPTIMIZATION: Extract all fields once in CTE, then filter on extracted timestamp
-- This avoids redundant JSON extraction and allows use of date_based_incremental_filter macro
with source_data as (
```

**AFTER:**
```sql
-- PERFORMANCE OPTIMIZATION: Extract all fields once in CTE, then filter on extracted timestamp
-- This avoids redundant JSON extraction and allows use of build_date_cte_filter macro
with source_data as (
```

**Files to update (20):**

| Chain | Files |
|-------|-------|
| abstract | `raw_abstract_transactions.sql`, `raw_abstract_blocks.sql`, `raw_abstract_events.sql` |
| berachain | `raw_berachain_transactions.sql`, `raw_berachain_blocks.sql`, `raw_berachain_events.sql` |
| celo | `raw_celo_transactions.sql`, `raw_celo_blocks.sql`, `raw_celo_events.sql` |
| linea | `raw_linea_transactions.sql`, `raw_linea_blocks.sql`, `raw_linea_events.sql` |
| soneium | `raw_soneium_transactions.sql`, `raw_soneium_events.sql` |
| tempo | `raw_tempo_transactions.sql`, `raw_tempo_events.sql`, `raw_tempo_blocks.sql`, `raw_tempo_tip20_transfers.sql` |
| worldchain | `raw_worldchain_transactions.sql`, `raw_worldchain_events.sql` |

**Execution:** Simple find-and-replace across all files:
```
OLD: "date_based_incremental_filter macro"
NEW: "build_date_cte_filter macro"
```

---

## Part C: Trim Phantom Column Comments (Optional, 11 files)

**Issue:** 11 Bronze trace files have multi-line comments explaining why phantom columns were removed. These can be trimmed to 1-line comments.

**BEFORE (e.g., `bronze_linea_traces.sql` lines 83-85):**
```sql
        -- FIX P3-2: Removed reward_type from coalesce — it's a phantom column (not in Linea parquet)
        coalesce(ct.trace_type, ct.call_type)::varchar(16777216) as type,
```

**AFTER:**
```sql
        -- reward_type removed: phantom column not in source parquet
        coalesce(ct.trace_type, ct.call_type)::varchar(16777216) as type,
```

This is optional cleanup. The existing comments are not incorrect, just verbose.

---

## Verification Checklist

1. **Validate schema.yml syntax:**
   ```bash
   cd ~/dbt/nextgen_dbt && source syncenv
   dbt parse 2>&1 | grep -i error
   ```

2. **Run new tests:**
   ```bash
   dbt test -s fact_evm_events fact_evm_transactions fact_evm_blocks fact_evm_traces
   ```

3. **Verify comment fix:** Grep for the old string to ensure all instances are replaced:
   ```bash
   grep -r "date_based_incremental_filter" nextgen_dbt/models/
   ```
   Expected: 0 results.

4. **Verify no SQL logic changed:** This PR should produce identical compiled SQL (comments are stripped at compile time).

---

## What NOT To Do

1. **Do NOT add `equal_rowcount` tests to the unified schema.yml.** The unified models UNION ALL across chains — rowcount tests need chain-level granularity. Chain-level Gold schema.yml files already have these tests (added in Session 30).

2. **Do NOT add full column descriptions for `fact_evm_transactions`, `fact_evm_blocks`, `fact_evm_traces`.** Only add PK columns and notable computed columns. Full column documentation belongs in the chain-level Gold schema.yml files (already done).

3. **Do NOT delete the phantom column comments entirely.** Keep a brief 1-line note so future developers understand why certain columns are absent.

4. **Do NOT modify the `fact_evm_events.sql` column list.** That was done in PR 01. This PR only creates the schema.yml that documents the corrected column list.
