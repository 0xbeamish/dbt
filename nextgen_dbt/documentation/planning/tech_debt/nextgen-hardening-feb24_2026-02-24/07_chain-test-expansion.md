# Phase 7: Chain Test Expansion -- compare_to_legacy for Remaining Chains

**PR Title:** `test: add compare_to_legacy tests for remaining chains`
**Risk Level:** Low
**Estimated Effort:** Medium (~4-6 hours)
**Files Modified:** ~9 (gold schema.yml files)

## Items Addressed

- **TD-14:** 9 chains lack `compare_to_legacy` tests in their gold `schema.yml` files

## Dependencies

- **Depends on:** Nothing (parallel-safe with Phases 1-5)
- **Blocks:** Nothing

---

## Background

The `compare_to_legacy` test macro (`macros/tests/test_compare_to_legacy.sql`, 612 lines) provides automated comparison between nextgen gold models and legacy production `fact_*` tables in `PC_DBT_DB.PROD`. It is controlled by the `run_legacy_comparison` variable (default: `false`, enabled via tag-based run). This ensures nextgen tables are data-equivalent to the legacy tables they replace.

**15 chains already have these tests:** Ethereum, Gnosis, Polygon, Arbitrum, Avalanche, BSC, Optimism, Unichain, Ink, Plasma, Berachain, Abstract, Codex, Story, Worldchain.

**9 chains are missing them:** Sei, Kaia, Monad, Celo, Linea, HyperEVM, Plume, Tempo, Soneium.

---

## Current State Audit

### Which chains actually need compare_to_legacy?

A `compare_to_legacy` test is only valid when a legacy production table exists at `PC_DBT_DB.PROD.FACT_<CHAIN>_*`. For newer chains that were onboarded directly into nextgen, there is no legacy equivalent.

| Chain | Provider | Legacy Tables Exist? | Fact Types Available (Legacy) | Action |
|-------|----------|---------------------|-------------------------------|--------|
| **Sei** | Dune | Yes -- `FACT_SEI_*` | blocks, transactions, events, traces | Add tests for all 4 fact types |
| **Kaia** | Dune | Partial -- events only confirmed | events | Already has events test; add blocks, transactions, traces |
| **Celo** | Goldsky | Yes -- `FACT_CELO_*` | blocks, transactions, events, traces | Add tests for all 4 fact types |
| **Linea** | Goldsky | Yes -- `FACT_LINEA_*` | blocks, transactions, events, traces | Add tests for all 4 fact types |
| **Monad** | Dune | No | N/A | Skip -- new chain, no legacy tables |
| **HyperEVM** | Goldsky | Yes | blocks, transactions, events, traces | Already has tests for all 4 fact types |
| **Plume** | Goldsky | Yes | blocks, transactions, events | Already has tests for transactions and events |
| **Tempo** | Goldsky | No | N/A | Skip -- new chain, no legacy tables |
| **Soneium** | Goldsky | No | N/A | Skip -- new chain, no legacy tables |

### Revised Scope

After the audit, the actual work is:

| Chain | Tests to Add | Tests Already Present |
|-------|-------------|----------------------|
| **Sei** | blocks, transactions, traces | events (already present) |
| **Kaia** | blocks, transactions, traces | events (already present) |
| **Celo** | blocks, transactions, events, traces | none |
| **Linea** | blocks, transactions, events, traces | none |
| **Plume** | blocks | transactions, events (already present) |

**HyperEVM** already has complete `compare_to_legacy` coverage (blocks, transactions, events, traces) -- no action needed.

**Monad, Tempo, Soneium** have no legacy tables -- skip with explicit N/A comments.

---

## Pre-Implementation Research Required

Before writing the YAML, the implementer MUST verify for each chain:

1. **Legacy table existence:** Query `PC_DBT_DB.INFORMATION_SCHEMA.TABLES` to confirm each `FACT_<CHAIN>_*` table exists:
   ```sql
   SELECT table_name, row_count, created, last_altered
   FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
   WHERE table_schema = 'PROD'
     AND table_name LIKE 'FACT_SEI_%'
   ORDER BY table_name
   LIMIT 20;
   ```
   Repeat for `FACT_KAIA_%`, `FACT_CELO_%`, `FACT_LINEA_%`, `FACT_PLUME_%`.

2. **Legacy column names:** For each confirmed legacy table, check the column names to determine `column_mappings`:
   ```sql
   SELECT column_name, data_type
   FROM PC_DBT_DB.INFORMATION_SCHEMA.COLUMNS
   WHERE table_schema = 'PROD'
     AND table_name = 'FACT_SEI_BLOCKS'
   ORDER BY ordinal_position
   LIMIT 50;
   ```

3. **Key column mapping patterns** (from existing chains):
   - Events: `topic_0` in nextgen maps to `topic_zero` in legacy
   - Blocks: `miner` may map to `builder`, `block_hash` may map to `hash`, `transaction_count` may map to `tx_count`
   - Transactions: `transaction_hash` may map to `tx_hash`, `gas_used` may map to `receipt_gas_used`, `input_data` may map to `input`
   - Traces: May need `join_override` if legacy uses `trace_id` format (see HyperEVM pattern)

---

## Test Pattern Reference

### Events (established pattern -- Ethereum, Kaia, Sei, Ink, etc.)

```yaml
    tests:
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_<chain>_events
          unique_key: [transaction_hash, event_index]
          include_columns: [topic_0, topics, data, contract_address, block_timestamp]
          column_mappings:
            topic_0: topic_zero
          aggregate_columns: []
          timestamp_columns: [block_timestamp]
```

### Blocks (established pattern -- Ethereum, Gnosis, HyperEVM, etc.)

```yaml
    tests:
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_<chain>_blocks
          unique_key: [block_number]
          include_columns: [miner, block_hash, transaction_count, gas_used, size, block_timestamp]
          column_mappings:
            miner: builder
            block_hash: hash
            transaction_count: tx_count
          aggregate_columns: [transaction_count, gas_used, size]
          numeric_columns: [transaction_count, gas_used, size]
          timestamp_columns: [block_timestamp]
```

Note: Column mappings (e.g., `miner: builder`) must be verified against each chain's actual legacy schema. Not all chains use the same legacy column names. Some chains may use `miner` in both legacy and nextgen (no mapping needed). The Ethereum pattern is a starting reference, not a universal template.

### Transactions (established pattern -- Ethereum, HyperEVM, Plume, etc.)

```yaml
    tests:
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_<chain>_transactions
          unique_key: [transaction_hash]
          include_columns: [gas_used, input_data, from_address, to_address, block_timestamp]
          column_mappings:
            gas_used: receipt_gas_used
            input_data: input
          aggregate_columns: [gas_used]
          numeric_columns: [gas_used]
          timestamp_columns: [block_timestamp]
```

Note: Flipside-sourced legacy tables may use `tx_hash` instead of `transaction_hash`. Dune-sourced legacy tables may use `transaction_hash`. Verify per chain.

### Traces (established pattern -- HyperEVM)

Trace tests are the most complex because legacy uses `trace_id` (composite string like `call_0x123..._0_5`) while nextgen uses separate `transaction_hash` + `identifier` columns. HyperEVM's `join_override` provides the reference:

```yaml
    tests:
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_<chain>_traces
          unique_key: [transaction_hash]
          join_override: "LOWER(n.type) || '_' || n.transaction_hash || '_' || REPLACE(REPLACE(REPLACE(n.identifier, '[', ''), ']', ''), ',', '_') = l.trace_id"
          include_columns: [from_address, to_address, input, output, gas, gas_used, block_timestamp]
          aggregate_columns: [gas, gas_used]
          numeric_columns: [gas, gas_used]
          timestamp_columns: [block_timestamp]
```

Note: The `join_override` may differ by provider. Flipside and Dune legacy traces may use a different `trace_id` format. Verify the legacy `trace_id` format before using this pattern. If legacy traces use `(transaction_hash, trace_index)` as the join key instead, use `unique_key: [transaction_hash, trace_index]` without `join_override`.

---

## Changes by Chain

### Chain: Sei (Dune) -- Add blocks, transactions, traces

**File:** `nextgen_dbt/models/chains/evm/sei/dune/gold/schema.yml`

Sei already has `compare_to_legacy` on `gold_sei_events` (line 261). Add tests to the remaining three models.

**Add to `gold_sei_blocks`** (after the `equal_rowcount` test, before `columns:`):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_sei_blocks
          unique_key: [block_number]
          include_columns: [miner, block_hash, gas_used, size, block_timestamp]
          column_mappings: {}          # Verify against legacy schema -- may need miner:builder, etc.
          aggregate_columns: [gas_used, size]
          numeric_columns: [gas_used, size]
          timestamp_columns: [block_timestamp]
```

**Add to `gold_sei_transactions`** (after the `equal_rowcount` test, before `columns:`):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_sei_transactions
          unique_key: [transaction_hash]
          include_columns: [gas_used, from_address, to_address, block_timestamp]
          column_mappings: {}          # Verify against legacy schema
          aggregate_columns: [gas_used]
          numeric_columns: [gas_used]
          timestamp_columns: [block_timestamp]
```

**Add to `gold_sei_traces`** (after the `equal_rowcount` test, before `columns:`):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_sei_traces
          unique_key: [transaction_hash]
          join_override: "LOWER(n.type) || '_' || n.transaction_hash || '_' || REPLACE(REPLACE(REPLACE(n.identifier, '[', ''), ']', ''), ',', '_') = l.trace_id"
          include_columns: [from_address, to_address, gas, gas_used, block_timestamp]
          aggregate_columns: [gas, gas_used]
          numeric_columns: [gas, gas_used]
          timestamp_columns: [block_timestamp]
```

### Chain: Kaia (Dune) -- Add blocks, transactions, traces

**File:** `nextgen_dbt/models/chains/evm/kaia/dune/gold/schema.yml`

Kaia already has `compare_to_legacy` on `gold_kaia_events` (line 261). Add tests to the remaining three models.

**Add to `gold_kaia_blocks`** (after the `equal_rowcount` test, before `columns:`):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_kaia_blocks
          unique_key: [block_number]
          include_columns: [miner, block_hash, gas_used, size, block_timestamp]
          column_mappings: {}          # Verify against legacy schema
          aggregate_columns: [gas_used, size]
          numeric_columns: [gas_used, size]
          timestamp_columns: [block_timestamp]
```

**Add to `gold_kaia_transactions`** (after the `equal_rowcount` test, before `columns:`):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_kaia_transactions
          unique_key: [transaction_hash]
          include_columns: [gas_used, from_address, to_address, block_timestamp]
          column_mappings: {}          # Verify against legacy schema
          aggregate_columns: [gas_used]
          numeric_columns: [gas_used]
          timestamp_columns: [block_timestamp]
```

**Add to `gold_kaia_traces`** (after the `equal_rowcount` test, before `columns:`):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_kaia_traces
          unique_key: [transaction_hash]
          join_override: "LOWER(n.type) || '_' || n.transaction_hash || '_' || REPLACE(REPLACE(REPLACE(n.identifier, '[', ''), ']', ''), ',', '_') = l.trace_id"
          include_columns: [from_address, to_address, gas, gas_used, block_timestamp]
          aggregate_columns: [gas, gas_used]
          numeric_columns: [gas, gas_used]
          timestamp_columns: [block_timestamp]
```

### Chain: Celo (Goldsky) -- Add all 4 fact types

**File:** `nextgen_dbt/models/chains/evm/celo/goldsky/gold/schema.yml`

Celo currently has zero `compare_to_legacy` tests. Add to all four gold models.

**Add to `gold_celo_blocks`** (after the `equal_rowcount` test, before `columns:`):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_celo_blocks
          unique_key: [block_number]
          include_columns: [miner, block_hash, gas_used, size, block_timestamp]
          column_mappings: {}          # Verify against legacy schema
          aggregate_columns: [gas_used, size]
          numeric_columns: [gas_used, size]
          timestamp_columns: [block_timestamp]
```

**Add to `gold_celo_transactions`** (after the `equal_rowcount` test):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_celo_transactions
          unique_key: [transaction_hash]
          include_columns: [gas_used, from_address, to_address, block_timestamp]
          column_mappings: {}          # Verify against legacy schema
          aggregate_columns: [gas_used]
          numeric_columns: [gas_used]
          timestamp_columns: [block_timestamp]
```

**Add to `gold_celo_events`** (after the `equal_rowcount` test):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_celo_events
          unique_key: [transaction_hash, event_index]
          include_columns: [topic_0, topics, data, contract_address, block_timestamp]
          column_mappings:
            topic_0: topic_zero
          aggregate_columns: []
          timestamp_columns: [block_timestamp]
```

**Add to `gold_celo_traces`** (after the `equal_rowcount` test):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_celo_traces
          unique_key: [transaction_hash]
          join_override: "LOWER(n.type) || '_' || n.transaction_hash || '_' || REPLACE(REPLACE(REPLACE(n.identifier, '[', ''), ']', ''), ',', '_') = l.trace_id"
          include_columns: [from_address, to_address, gas, gas_used, block_timestamp]
          aggregate_columns: [gas, gas_used]
          numeric_columns: [gas, gas_used]
          timestamp_columns: [block_timestamp]
```

**Celo-specific caveat:** Celo underwent an L1-to-L2 migration at block 31,056,500 (March 2025). Legacy tables may only contain L1 data. The `compare_to_legacy` test should naturally handle this because it compares on overlapping block ranges, but document any row count differences as expected (nextgen may have additional L2 blocks not in legacy).

### Chain: Linea (Goldsky) -- Add all 4 fact types

**File:** `nextgen_dbt/models/chains/evm/linea/goldsky/gold/schema.yml`

Linea currently has zero `compare_to_legacy` tests. Add to all four gold models.

**Add to `gold_linea_blocks`** (after the `equal_rowcount` test, before `columns:`):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_linea_blocks
          unique_key: [block_number]
          include_columns: [miner, block_hash, gas_used, size, block_timestamp]
          column_mappings: {}          # Verify against legacy schema
          aggregate_columns: [gas_used, size]
          numeric_columns: [gas_used, size]
          timestamp_columns: [block_timestamp]
```

**Add to `gold_linea_transactions`** (after the `equal_rowcount` test):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_linea_transactions
          unique_key: [transaction_hash]
          include_columns: [gas_used, input_data, from_address, to_address, block_timestamp]
          column_mappings:
            gas_used: receipt_gas_used
            input_data: input
          aggregate_columns: [gas_used]
          numeric_columns: [gas_used]
          timestamp_columns: [block_timestamp]
```

**Add to `gold_linea_events`** (after the `equal_rowcount` test, before `columns:`):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_linea_events
          unique_key: [transaction_hash, event_index]
          include_columns: [topic_0, topics, data, contract_address, block_timestamp]
          column_mappings:
            topic_0: topic_zero
          aggregate_columns: []
          timestamp_columns: [block_timestamp]
```

**Add to `gold_linea_traces`** (after the `equal_rowcount` test, before `columns:`):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_linea_traces
          unique_key: [transaction_hash]
          join_override: "LOWER(n.type) || '_' || n.transaction_hash || '_' || REPLACE(REPLACE(REPLACE(n.identifier, '[', ''), ']', ''), ',', '_') = l.trace_id"
          include_columns: [from_address, to_address, gas, gas_used, block_timestamp]
          aggregate_columns: [gas, gas_used]
          numeric_columns: [gas, gas_used]
          timestamp_columns: [block_timestamp]
```

### Chain: Plume (Goldsky) -- Add blocks only

**File:** `nextgen_dbt/models/chains/evm/plume/goldsky/gold/schema.yml`

Plume already has `compare_to_legacy` on transactions (line 113) and events (line 215). Add blocks test only.

Note: Plume gold blocks uses the slimmed schema with `additional_chain_metadata` VARIANT (consensus fields packed in). The legacy `fact_plume_blocks` may have these columns at the top level. The `include_columns` should only reference columns that exist in both schemas.

**Add to `gold_plume_blocks`** (after the `equal_rowcount` test, before `columns:`):

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_plume_blocks
          unique_key: [block_number]
          include_columns: [miner, block_hash, gas_used, size, block_timestamp]
          column_mappings: {}          # Verify against legacy schema
          aggregate_columns: [gas_used, size]
          numeric_columns: [gas_used, size]
          timestamp_columns: [block_timestamp]
```

### Chains with No Legacy Tables -- Explicit N/A Documentation

For **Monad**, **Tempo**, and **Soneium**, no changes are made. Their schema.yml files should contain a comment (if not already present) explaining why `compare_to_legacy` is not applicable.

**Tempo** already has these comments (lines 133, 200, 213 in `gold/schema.yml`):
```yaml
    # No legacy comparison test - fact_tempo_blocks does not exist in legacy
    # No legacy comparison test - Tempo nextgen is new implementation
```

**Monad** and **Soneium** do not have explicit comments. Add YAML comments to each model entry in their schema.yml files:

**File:** `nextgen_dbt/models/chains/evm/monad/dune/gold/schema.yml`
Add comment after `equal_rowcount` test on each model:
```yaml
    # No legacy comparison test - Monad was onboarded directly to nextgen (no legacy fact_ tables)
```

**File:** `nextgen_dbt/models/chains/evm/soneium/goldsky/gold/schema.yml`
Add comment after `equal_rowcount` test on each model:
```yaml
    # No legacy comparison test - Soneium was onboarded directly to nextgen (no legacy fact_ tables)
```

---

## Complete File List

| # | File | Action | Tests Added | N/A Comments Added |
|---|------|--------|------------|-------------------|
| 1 | `models/chains/evm/sei/dune/gold/schema.yml` | Add tests to 3 models | 3 (blocks, txs, traces) | 0 |
| 2 | `models/chains/evm/kaia/dune/gold/schema.yml` | Add tests to 3 models | 3 (blocks, txs, traces) | 0 |
| 3 | `models/chains/evm/celo/goldsky/gold/schema.yml` | Add tests to 4 models | 4 (blocks, txs, events, traces) | 0 |
| 4 | `models/chains/evm/linea/goldsky/gold/schema.yml` | Add tests to 4 models | 4 (blocks, txs, events, traces) | 0 |
| 5 | `models/chains/evm/plume/goldsky/gold/schema.yml` | Add test to 1 model | 1 (blocks) | 0 |
| 6 | `models/chains/evm/monad/dune/gold/schema.yml` | Add N/A comments | 0 | 4 |
| 7 | `models/chains/evm/soneium/goldsky/gold/schema.yml` | Add N/A comments | 0 | 2 |

**Total: 7 files modified, 15 tests added, 6 N/A comments added.**

Note: HyperEVM (`models/chains/evm/hyperevm/goldsky/gold/schema.yml`) already has complete coverage and Tempo already has N/A comments -- no changes needed for either.

---

## Verification Checklist

After making all changes, verify correctness:

- [ ] `cd ~/dbt/nextgen_dbt && dbt compile` -- confirms all YAML is syntactically valid
- [ ] `dbt ls -s tag:legacy_comparison` -- verify the 15 new tests are discovered alongside existing ones
- [ ] Run one test per chain to validate the test definitions work:
  ```bash
  dbt test -s gold_sei_blocks --vars '{"run_legacy_comparison": true}'
  dbt test -s gold_celo_events --vars '{"run_legacy_comparison": true}'
  dbt test -s gold_linea_blocks --vars '{"run_legacy_comparison": true}'
  ```
- [ ] Document any known/expected discrepancies (e.g., Celo L1-to-L2 migration boundary)
- [ ] Full legacy comparison suite passes (or failures are documented as known differences):
  ```bash
  dbt test -s tag:legacy_comparison --vars '{"run_legacy_comparison": true}'
  ```

---

## What NOT To Do

- **Do NOT add `compare_to_legacy` tests for chains that have no legacy production tables** (Monad, Tempo, Soneium). These chains were onboarded directly into nextgen and have no `fact_*` tables to compare against.
- **Do NOT modify the test macro itself** (`macros/tests/test_compare_to_legacy.sql`). It is generic and works for all chains. Any chain-specific behavior should be handled through the test parameters (`column_mappings`, `join_override`, etc.).
- **Do NOT enable these tests by default.** They should only run when `run_legacy_comparison: true` is explicitly passed. The `config.enabled` flag ensures they are skipped during normal CI/CD runs.
- **Do NOT try to fix data discrepancies found by the tests in this PR.** Just document them. Fixing discrepancies requires investigation into whether the legacy or nextgen data is correct, which is a separate effort.
- **Do NOT assume column mappings are identical across chains.** Each chain's legacy tables may use different column naming conventions depending on when they were onboarded and which data provider was used. Always verify against `PC_DBT_DB.INFORMATION_SCHEMA.COLUMNS`.
- **Do NOT add trace tests without verifying the `trace_id` format** in the legacy table. The `join_override` pattern from HyperEVM (`type_txhash_identifier`) may not apply to all chains. Some legacy tables may use `(transaction_hash, trace_index)` as the join key instead.
- **Do NOT use placeholder `column_mappings: {}` in the final PR.** The templates above use `{}` as a placeholder -- the implementer must replace these with actual mappings after verifying against the legacy schema. If no mapping is needed (column names match), use an empty map or omit the parameter entirely.

---

## Known Risks and Mitigations

| Risk | Likelihood | Impact | Mitigation |
|------|-----------|--------|------------|
| Legacy table does not exist for a claimed chain | Low | Test fails at compile time | Pre-implementation Snowflake query (step 1 above) |
| Column mapping mismatch | Medium | Test produces false negatives | Verify all mappings against `INFORMATION_SCHEMA.COLUMNS` |
| Celo L1/L2 boundary causes row count differences | High | Test reports expected discrepancy | Document in test comment; use `where` filter if needed |
| Trace `join_override` format differs by provider | Medium | Test fails with 0 matched rows | Verify legacy `trace_id` format before using join_override |
| Tests time out on large chains (Sei, Celo, Linea) | Low | Test hangs | Tests only run on demand via var flag; monitor execution time |

---

## Ordering Notes

This PR can be merged independently and in parallel with Phases 1-5. All changes are additive (new test entries in `schema.yml`) and do not modify any model SQL, materialization, or config. The tests are disabled by default and only run when explicitly triggered via `--vars '{"run_legacy_comparison": true}'`.
