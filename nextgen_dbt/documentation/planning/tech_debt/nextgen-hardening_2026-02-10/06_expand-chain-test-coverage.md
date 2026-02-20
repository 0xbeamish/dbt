# Phase 6: Expand Chain Test Coverage

**PR Title:** `test: add missing tests across chain bronze, silver, and gold layers`
**Risk Level:** Low
**Estimated Effort:** 3-4 hours
**Files Modified:** ~15 schema.yml files

## Items Addressed
- TD-11: 18 Goldsky silver models have zero tests
- TD-12: compare_to_legacy test coverage (see update below)

### TD-12 Status Update (2026-02)

`compare_to_legacy` tests now exist for **13+ chains**: Ethereum, Kaia, Abstract, Berachain, HyperEVM, Gnosis, Ink, Story, Unichain, Plasma, Worldchain, Sei, Polygon.

**Remaining chains without `compare_to_legacy`:** BSC, Optimism, Avalanche, Celo, Monad, Tempo, Linea, Soneium.

## Dependencies
- **Depends on:** Nothing (parallel-safe)
- **Blocks:** Nothing

---

## Current State Audit

### Test Coverage Summary by Chain/Layer

| Chain | Provider | Bronze Tests | Silver Tests | Gold Tests |
|-------|----------|-------------|--------------|------------|
| **Ethereum** | Flipside | `equal_rowcount` + `timestamp_range_match` on all 4 models | Disabled (silver skipped) -- has `not_null`/`unique` on disabled models | `compare_to_legacy` on blocks, txs, events |
| **Kaia** | Dune | `equal_rowcount` + `timestamp_range_match` on all 4 models | Disabled (silver skipped) -- has `not_null`/`unique` on disabled models | `compare_to_legacy` on events only |
| **Optimism** | Flipside | **0 tests** on all 4 core models + 4 genesis models | 0 tests on `silver_optimism_events` | **0 tests** on all 4 gold models |
| **BSC** | Flipside | **0 tests** on all 4 models | No silver layer | **0 tests** on all 4 gold models |
| **Avalanche** | Flipside | **0 tests** on all 4 models | No silver layer | **0 tests** on all 4 gold models |
| **Abstract** | Goldsky | `equal_rowcount` + `timestamp_range_match` on 3 models | `equal_rowcount` on blocks/txs, `timestamp_range_match` + `relationships` on events | `equal_rowcount` + `compare_to_legacy` on txs/events, `equal_rowcount` + `relationships` on blocks |
| **HyperEVM** | Goldsky | `equal_rowcount` + `timestamp_range_match` on blocks/txs/traces, `timestamp_range_match` only on events | `unique_combination_of_columns` + `timestamp_range_match` + `relationships` on events, `timestamp_range_match` + `relationships` on traces | `equal_rowcount` + `compare_to_legacy` + `relationships` on all 4 models |
| **Plasma** | Goldsky | `equal_rowcount` + `timestamp_range_match` + `relationships` on all 4 models | `equal_rowcount` on blocks/txs, `timestamp_range_match` + `relationships` on events/traces | `equal_rowcount` + `compare_to_legacy` + `relationships` on all 4 models |
| **Tempo** | Goldsky | `equal_rowcount` + `timestamp_range_match` + `relationships` on all 4+1 models | `timestamp_range_match` + `relationships` on events, `not_null` on override_decoded_log | `equal_rowcount` + `relationships` on blocks/txs, `equal_rowcount` on events |
| **Worldchain** | Goldsky | `equal_rowcount` + `timestamp_range_match` on all 4 models, `relationships` on txs/blocks | `timestamp_range_match` + `relationships` on events/traces | `equal_rowcount` + `compare_to_legacy` on txs/events, `equal_rowcount` + `relationships` on blocks, `equal_rowcount` on traces |

### Key Gaps Identified

1. **Optimism bronze:** 0 tests on `bronze_optimism_blocks`, `bronze_optimism_transactions`, `bronze_optimism_events`, `bronze_optimism_traces` (4 core incremental models)
2. **BSC bronze:** 0 tests on `bronze_bsc_blocks`, `bronze_bsc_transactions`, `bronze_bsc_events`, `bronze_bsc_traces`
3. **Avalanche bronze:** 0 tests on `bronze_avalanche_blocks`, `bronze_avalanche_transactions`, `bronze_avalanche_events`, `bronze_avalanche_traces`
4. **Optimism silver:** 0 tests on `silver_optimism_events`
5. **Optimism gold:** 0 tests on `gold_optimism_blocks`, `gold_optimism_transactions`, `gold_optimism_events`, `gold_optimism_traces`
6. **BSC gold:** 0 tests on `gold_bsc_blocks`, `gold_bsc_transactions`, `gold_bsc_events`, `gold_bsc_traces`
7. **Avalanche gold:** 0 tests on `gold_avalanche_blocks`, `gold_avalanche_transactions`, `gold_avalanche_events`, `gold_avalanche_traces`
8. **Abstract silver:** Missing `equal_rowcount` on `silver_abstract_events` (only has `timestamp_range_match`)
9. **HyperEVM bronze events:** Missing `equal_rowcount` (intentional -- 2 known bad transactions excluded)
10. **Worldchain silver:** Missing `has_override`/`override_event_type`/`override_decoded_log` column descriptions on events

---

## Test Pattern Reference

### Bronze Tests (from Ethereum/Kaia reference)

Every bronze model should have two model-level tests that validate the raw-to-bronze transformation preserved data:

```yaml
  - name: bronze_<chain>_<fact_type>
    description: "Bronze layer for <Chain> <fact_type>"
    config:
      materialized: incremental
      database: BRONZE
      schema: <CHAIN_UPPER>
    tests:
      # Test 1: Row count parity -- no rows gained or lost in transformation
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_<chain>_<fact_type>')
          name: bronze_<fact_type>_rowcount_matches_raw

      # Test 2: Timestamp coverage -- min/max timestamps match between layers
      - timestamp_range_match:
          upstream_model: ref('raw_<chain>_<fact_type>')
          name: bronze_<fact_type>_timestamp_range_matches_raw
```

**What each test does:**
- `dbt_utils.equal_rowcount`: Compares `COUNT(*)` between bronze and its upstream raw model. Catches row duplication or accidental filtering.
- `timestamp_range_match`: Custom test that compares `MIN(block_timestamp)` and `MAX(block_timestamp)` between bronze and raw. Catches truncated date ranges from bad incremental logic.

**Note for Dune sources (Kaia):** When the raw layer uses `DATE` instead of `TIMESTAMP`, pass the column mapping parameters:
```yaml
      - timestamp_range_match:
          upstream_model: ref('raw_<chain>_<fact_type>')
          timestamp_column: block_date
          upstream_timestamp_column: BLOCK_DATE
          name: bronze_<fact_type>_date_range_matches_raw
```

### Silver Tests (from Abstract/Plasma/HyperEVM reference)

Silver models that do real enrichment (Goldsky events/traces that join to transactions for `tx_from_address`/`tx_to_address`) should have:

```yaml
  - name: silver_<chain>_events
    config:
      materialized: incremental
      database: SILVER
      schema: <CHAIN_UPPER>
    tests:
      # Timestamp range coverage matches upstream bronze
      - timestamp_range_match:
          upstream_model: ref('bronze_<chain>_events')
          name: silver_events_timestamp_range_matches_bronze
    columns:
      - name: transaction_hash
        tests:
          # FK validation -- every silver event's tx_hash exists in bronze transactions
          - relationships:
              to: ref('bronze_<chain>_transactions')
              field: transaction_hash
              name: silver_events_tx_exists_in_bronze_transactions
```

For silver models that UNION multiple sources (like Optimism events = bronze_events + genesis transfers), `equal_rowcount` is not valid since silver will have MORE rows than any single bronze source. Use `timestamp_range_match` instead.

### Gold Tests (from Ethereum/HyperEVM/Plasma reference)

Gold models should validate the data flow from their upstream layer. For chains that have legacy tables, add `compare_to_legacy`:

```yaml
  - name: gold_<chain>_blocks
    config:
      materialized: incremental
      database: GOLD
      schema: <CHAIN_UPPER>
    tests:
      # Data flow: Gold reads from bronze (or silver for events/traces on Goldsky chains)
      - dbt_utils.equal_rowcount:
          compare_model: ref('bronze_<chain>_blocks')
          name: gold_blocks_rowcount_matches_bronze

      # Legacy comparison (only for chains with legacy fact_ tables)
      - compare_to_legacy:
          tags: ['legacy_comparison']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
          legacy_table: fact_<chain>_blocks
          unique_key: [block_number]
          include_columns: [miner, block_hash, tx_count, gas_used, size, block_timestamp]
          column_mappings:
            miner: builder
            block_hash: hash
          aggregate_columns: [tx_count, gas_used, size]
          numeric_columns: [tx_count, gas_used, size]
          timestamp_columns: [block_timestamp]
```

---

## Changes by Chain

### Chain: Optimism -- Bronze (Flipside)

**File:** `nextgen_dbt/models/chains/evm/optimism/flipside/bronze/schema.yml`

Add `tests:` blocks to each of the 4 core incremental models. Do NOT add tests to the genesis stablecoin transfer models (they are static `table` materializations, not incremental from raw).

**Add to `bronze_optimism_blocks`** (insert after `schema: OPTIMISM` in the config block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_optimism_blocks')
          name: bronze_blocks_rowcount_matches_raw
      - timestamp_range_match:
          upstream_model: ref('raw_optimism_blocks')
          name: bronze_blocks_timestamp_range_matches_raw
```

**Add to `bronze_optimism_transactions`** (insert after `schema: OPTIMISM` in the config block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_optimism_transactions')
          name: bronze_transactions_rowcount_matches_raw
      - timestamp_range_match:
          upstream_model: ref('raw_optimism_transactions')
          name: bronze_transactions_timestamp_range_matches_raw
```

**Add to `bronze_optimism_events`** (insert after `schema: OPTIMISM` in the config block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_optimism_events')
          name: bronze_events_rowcount_matches_raw
      - timestamp_range_match:
          upstream_model: ref('raw_optimism_events')
          name: bronze_events_timestamp_range_matches_raw
```

**Add to `bronze_optimism_traces`** (insert after `schema: OPTIMISM` in the config block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_optimism_traces')
          name: bronze_traces_rowcount_matches_raw
      - timestamp_range_match:
          upstream_model: ref('raw_optimism_traces')
          name: bronze_traces_timestamp_range_matches_raw
```

### Chain: BSC -- Bronze (Flipside)

**File:** `nextgen_dbt/models/chains/evm/bsc/flipside/bronze/schema.yml`

Add `tests:` blocks to each of the 4 models.

**Add to `bronze_bsc_blocks`** (insert after `schema: BSC` in the config block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_bsc_blocks')
          name: bronze_blocks_rowcount_matches_raw
      - timestamp_range_match:
          upstream_model: ref('raw_bsc_blocks')
          name: bronze_blocks_timestamp_range_matches_raw
```

**Add to `bronze_bsc_transactions`** (insert after `schema: BSC` in the config block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_bsc_transactions')
          name: bronze_transactions_rowcount_matches_raw
      - timestamp_range_match:
          upstream_model: ref('raw_bsc_transactions')
          name: bronze_transactions_timestamp_range_matches_raw
```

**Add to `bronze_bsc_events`** (insert after `schema: BSC` in the config block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_bsc_events')
          name: bronze_events_rowcount_matches_raw
      - timestamp_range_match:
          upstream_model: ref('raw_bsc_events')
          name: bronze_events_timestamp_range_matches_raw
```

**Add to `bronze_bsc_traces`** (insert after `schema: BSC` in the config block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_bsc_traces')
          name: bronze_traces_rowcount_matches_raw
      - timestamp_range_match:
          upstream_model: ref('raw_bsc_traces')
          name: bronze_traces_timestamp_range_matches_raw
```

### Chain: Avalanche -- Bronze (Flipside)

**File:** `nextgen_dbt/models/chains/evm/avalanche/flipside/bronze/schema.yml`

Add `tests:` blocks to each of the 4 models.

**Add to `bronze_avalanche_blocks`** (insert after `schema: AVALANCHE` in the config block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_avalanche_blocks')
          name: bronze_blocks_rowcount_matches_raw
      - timestamp_range_match:
          upstream_model: ref('raw_avalanche_blocks')
          name: bronze_blocks_timestamp_range_matches_raw
```

**Add to `bronze_avalanche_transactions`** (insert after `schema: AVALANCHE` in the config block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_avalanche_transactions')
          name: bronze_transactions_rowcount_matches_raw
      - timestamp_range_match:
          upstream_model: ref('raw_avalanche_transactions')
          name: bronze_transactions_timestamp_range_matches_raw
```

**Add to `bronze_avalanche_events`** (insert after `schema: AVALANCHE` in the config block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_avalanche_events')
          name: bronze_events_rowcount_matches_raw
      - timestamp_range_match:
          upstream_model: ref('raw_avalanche_events')
          name: bronze_events_timestamp_range_matches_raw
```

**Add to `bronze_avalanche_traces`** (insert after `schema: AVALANCHE` in the config block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('raw_avalanche_traces')
          name: bronze_traces_rowcount_matches_raw
      - timestamp_range_match:
          upstream_model: ref('raw_avalanche_traces')
          name: bronze_traces_timestamp_range_matches_raw
```

### Chain: Optimism -- Silver

**File:** `nextgen_dbt/models/chains/evm/optimism/flipside/silver/schema.yml`

Optimism silver events is a UNION of `bronze_optimism_events` + 4 genesis stablecoin transfer models. We cannot use `equal_rowcount` against any single upstream. Use `timestamp_range_match` instead.

**Add tests to `silver_optimism_events`** (insert after the `config:` block, before `columns:`):
```yaml
    tests:
      # Timestamp range should at minimum cover what bronze_optimism_events covers
      # Note: Silver has MORE rows than bronze due to genesis transfers UNION
      - timestamp_range_match:
          upstream_model: ref('bronze_optimism_events')
          name: silver_events_timestamp_range_matches_bronze
```

### Chain: Optimism -- Gold (Flipside)

**File:** `nextgen_dbt/models/chains/evm/optimism/flipside/gold/schema.yml`

For Optimism, gold blocks/transactions/traces read from bronze (no silver). Gold events reads from `silver_optimism_events`.

**Add to `gold_optimism_blocks`** (insert after the `config:` block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('bronze_optimism_blocks')
          name: gold_blocks_rowcount_matches_bronze
```

**Add to `gold_optimism_transactions`** (insert after the `config:` block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('bronze_optimism_transactions')
          name: gold_transactions_rowcount_matches_bronze
```

**Add to `gold_optimism_events`** (insert after the `config:` block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('silver_optimism_events')
          name: gold_events_rowcount_matches_silver
```

**Add to `gold_optimism_traces`** (insert after the `config:` block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('bronze_optimism_traces')
          name: gold_traces_rowcount_matches_bronze
```

### Chain: BSC -- Gold (Flipside)

**File:** `nextgen_dbt/models/chains/evm/bsc/flipside/gold/schema.yml`

BSC has no silver layer. Gold reads directly from bronze for all 4 models.

**Add to `gold_bsc_blocks`** (insert after the `config:` block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('bronze_bsc_blocks')
          name: gold_blocks_rowcount_matches_bronze
```

**Add to `gold_bsc_transactions`** (insert after the `config:` block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('bronze_bsc_transactions')
          name: gold_transactions_rowcount_matches_bronze
```

**Add to `gold_bsc_events`** (insert after the `config:` block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('bronze_bsc_events')
          name: gold_events_rowcount_matches_bronze
```

**Add to `gold_bsc_traces`** (insert after the `config:` block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('bronze_bsc_traces')
          name: gold_traces_rowcount_matches_bronze
```

### Chain: Avalanche -- Gold (Flipside)

**File:** `nextgen_dbt/models/chains/evm/avalanche/flipside/gold/schema.yml`

Avalanche has no silver layer. Gold reads directly from bronze for all 4 models.

**Add to `gold_avalanche_blocks`** (insert after the `config:` block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('bronze_avalanche_blocks')
          name: gold_blocks_rowcount_matches_bronze
```

**Add to `gold_avalanche_transactions`** (insert after the `config:` block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('bronze_avalanche_transactions')
          name: gold_transactions_rowcount_matches_bronze
```

**Add to `gold_avalanche_events`** (insert after the `config:` block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('bronze_avalanche_events')
          name: gold_events_rowcount_matches_bronze
```

**Add to `gold_avalanche_traces`** (insert after the `config:` block, before `columns:`):
```yaml
    tests:
      - dbt_utils.equal_rowcount:
          compare_model: ref('bronze_avalanche_traces')
          name: gold_traces_rowcount_matches_bronze
```

---

## Complete File List

| # | File | Action | Tests Added |
|---|------|--------|-------------|
| 1 | `models/chains/evm/optimism/flipside/bronze/schema.yml` | Add tests to 4 models | 8 (2 per model) |
| 2 | `models/chains/evm/bsc/flipside/bronze/schema.yml` | Add tests to 4 models | 8 (2 per model) |
| 3 | `models/chains/evm/avalanche/flipside/bronze/schema.yml` | Add tests to 4 models | 8 (2 per model) |
| 4 | `models/chains/evm/optimism/flipside/silver/schema.yml` | Add tests to 1 model | 1 |
| 5 | `models/chains/evm/optimism/flipside/gold/schema.yml` | Add tests to 4 models | 4 |
| 6 | `models/chains/evm/bsc/flipside/gold/schema.yml` | Add tests to 4 models | 4 |
| 7 | `models/chains/evm/avalanche/flipside/gold/schema.yml` | Add tests to 4 models | 4 |

**Total: 7 files modified, 37 tests added.**

---

## Verification Checklist

After making all changes, verify correctness without touching production:

- [ ] `cd ~/dbt/nextgen_dbt && dbt compile` -- confirms all YAML is syntactically valid
- [ ] `dbt ls -s tag:test` -- verify the new tests are discovered
- [ ] Spot-check one test per layer type to confirm it runs cleanly in dev:
  - [ ] `dbt test -s bronze_optimism_blocks` -- verify `equal_rowcount` and `timestamp_range_match` pass
  - [ ] `dbt test -s silver_optimism_events` -- verify `timestamp_range_match` passes
  - [ ] `dbt test -s gold_optimism_blocks` -- verify `equal_rowcount` passes
- [ ] Verify no tests run against disabled models (BSC/Avalanche silver are absent, Ethereum/Kaia silver are `enabled: false`)
- [ ] Confirm `dbt test` does not fail on any existing tests (regression check)

---

## What NOT To Do

- Do NOT add `compare_to_legacy` tests to chains that do not have legacy `fact_` tables (Abstract, Tempo do not have legacy blocks/traces tables -- only some have legacy txs/events). The existing gold schema.yml files already handle this with `# No legacy comparison test` comments.
- Do NOT add `equal_rowcount` tests to silver models that UNION multiple sources (e.g., `silver_optimism_events` UNIONs bronze events + 4 genesis transfer models, so its row count will NOT match any single upstream).
- Do NOT add `equal_rowcount` to `bronze_hyperevm_events` -- this model intentionally excludes 2 known bad transactions, so its row count validly differs from raw.
- Do NOT add tests to disabled models (silver models with `enabled: false`). They are stub definitions that never materialize.
- Do NOT modify test names that already exist -- the `name:` field is used as a stable identifier in CI/CD.
- Do NOT add `not_null`/`unique` column-level tests to bronze or gold at this time. The inter-layer `equal_rowcount` and `timestamp_range_match` tests are the highest-value, lowest-risk additions. Column-level tests are a separate effort after these pass reliably.
- Do NOT add `compare_to_legacy` tests in this PR. That is a separate effort requiring investigation of which legacy tables exist for each chain. Several chains already have them (Abstract, HyperEVM, Plasma, Worldchain, Kaia gold events). The remaining chains (Optimism, BSC, Avalanche) need a dedicated analysis of their legacy table schemas before `compare_to_legacy` tests can be authored correctly.

---

## Ordering Notes

This PR can be merged independently. All 37 new tests are additive -- they validate existing data flow but do not change any model logic, SQL, or materialization behavior. If any test fails, it indicates a pre-existing data integrity issue that was previously undetected (which is itself valuable information).
