# Phase 6: Source Freshness Monitoring + Unique Key Tests

**PR Title:** `test: add source freshness monitoring and unique key tests`
**Risk:** Low | **Effort:** Medium | **Files Modified:** ~50

**Items Addressed:** TD-04 (source freshness), TD-05 (unique key tests)

---

## Context

The nextgen_dbt project has zero source freshness checks across all 34 source YAML files and a significant gap in uniqueness test coverage. Of 354 models that define a `unique_key`, only ~107 have a corresponding `unique_combination_of_columns` test. This means duplicate rows can silently accumulate in 247 models without detection.

This phase is **parallel-safe** with Phases 1-5 because it only modifies `*_sources.yml` and `schema.yml` files -- no model SQL is touched.

---

## TD-04: Source Freshness

### Current State

All 34 source YAML files have no `freshness` or `loaded_at_field` configuration:

```yaml
# Every source file looks like this (no freshness)
sources:
  - name: OPTIMISM_FLIPSIDE
    database: optimism_flipside
    schema: core
    tables:
      - name: fact_event_logs
```

### Provider-Specific Freshness Strategy

Different data providers have different latency characteristics. Freshness thresholds must account for normal provider lag to avoid false alarms.

#### Flipside Sources (7 chains)

Flipside data typically lands within 6-12 hours. Most Flipside tables have `_inserted_timestamp` or `block_timestamp` available.

| Source File | loaded_at_field | warn_after | error_after |
|------------|----------------|------------|-------------|
| `ethereum_sources.yml` | `block_timestamp` | 12 hours | 24 hours |
| `arbitrum_sources.yml` | `block_timestamp` | 12 hours | 24 hours |
| `optimism_sources.yml` | `block_timestamp` | 12 hours | 24 hours |
| `avalanche_sources.yml` | `block_timestamp` | 12 hours | 24 hours |
| `bsc_sources.yml` | `block_timestamp` | 12 hours | 24 hours |
| `polygon_sources.yml` | `block_timestamp` | 12 hours | 24 hours |
| `gnosis_sources.yml` (disabled) | `block_timestamp` | 12 hours | 24 hours |

**Flipside source-level config pattern:**

```yaml
sources:
  - name: ETHEREUM_FLIPSIDE
    database: ethereum_flipside
    schema: core
    freshness:
      warn_after: {count: 12, period: hour}
      error_after: {count: 24, period: hour}
    loaded_at_field: block_timestamp
    tables:
      - name: fact_blocks
      - name: fact_event_logs
      - name: fact_transactions
      - name: fact_traces
```

**Note on Optimism:** The `optimism_sources.yml` has two source groups: `OPTIMISM_FLIPSIDE` and `OPTIMISM_GENESIS_LANDING`. The genesis landing tables are static (one-time load from 2021-11-11) and should **not** have freshness checks. Apply freshness only to the `OPTIMISM_FLIPSIDE` source group.

#### Goldsky Sources (15+ chains)

Goldsky provides near-real-time data via parquet ingestion. All Goldsky sources use the `PROD_LANDING` source name pointing to `LANDING_DATABASE.PROD_LANDING`. The `loaded_at_field` depends on whether the parquet has a `block_timestamp` column -- for Goldsky parquet tables, this is not a direct column but extracted from `parquet_raw` at the RAW layer. However, Snowpipe provides `load_timestamp_utc_snowpipe` as metadata on some tables.

**Challenge:** Goldsky parquet sources store data as `parquet_raw VARIANT` -- there is no top-level `block_timestamp` column to use for freshness. The `load_timestamp_utc_snowpipe` column exists on some tables but not consistently.

**Approach for Goldsky:** Use `loaded_at_field: load_timestamp_utc_snowpipe` where available. For tables without it, we have two options:
1. Skip freshness on those tables (document why)
2. Use a Snowflake metadata column like `METADATA$FILE_LAST_MODIFIED`

For this PR, apply freshness only to Goldsky sources that have `load_timestamp_utc_snowpipe` or a similar timestamp column. Audit each source file during implementation.

| Source File | loaded_at_field | warn_after | error_after |
|------------|----------------|------------|-------------|
| `ink_sources.yml` | TBD (audit needed) | 6 hours | 12 hours |
| `abstract_sources.yml` | TBD (audit needed) | 6 hours | 12 hours |
| `celo_sources.yml` | TBD (audit needed) | 6 hours | 12 hours |
| `codex_sources.yml` | TBD (audit needed) | 6 hours | 12 hours |
| `hyperevm_sources.yml` | TBD (audit needed) | 6 hours | 12 hours |
| `plasma_sources.yml` | TBD (audit needed) | 6 hours | 12 hours |
| `plume_sources.yml` | TBD (audit needed) | 6 hours | 12 hours |
| `soneium_sources.yml` | TBD (audit needed) | 6 hours | 12 hours |
| `story_sources.yml` | TBD (audit needed) | 6 hours | 12 hours |
| `tempo_sources.yml` | TBD (audit needed) | 6 hours | 12 hours |
| `unichain_sources.yml` | TBD (audit needed) | 6 hours | 12 hours |
| `worldchain_sources.yml` | TBD (audit needed) | 6 hours | 12 hours |
| `berachain_sources.yml` (disabled) | skip | -- | -- |
| `linea_sources.yml` (disabled) | skip | -- | -- |

**Goldsky source-level config pattern (when loaded_at_field is available):**

```yaml
sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    freshness:
      warn_after: {count: 6, period: hour}
      error_after: {count: 12, period: hour}
    loaded_at_field: load_timestamp_utc_snowpipe
    tables:
      - name: raw_ink_blocks_parquet
      - name: raw_ink_transactions_parquet
      - name: raw_ink_logs_parquet
      - name: raw_ink_traces_parquet
```

**If no timestamp column is available**, add a YAML comment explaining why freshness is skipped:

```yaml
sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    # freshness: skipped — Goldsky parquet tables have no top-level timestamp column.
    # Data is stored as parquet_raw VARIANT. Monitor via Dagster pipeline alerts instead.
    tables:
      - name: raw_ink_blocks_parquet
```

#### Dune Sources (3 chains)

Dune data has longer lag (typically 12-24 hours). Dune tables use `BLOCK_TIME` or `block_time` as the timestamp column.

| Source File | loaded_at_field | warn_after | error_after |
|------------|----------------|------------|-------------|
| `kaia_sources.yml` | `BLOCK_TIME` | 24 hours | 48 hours |
| `monad_sources.yml` | `BLOCK_TIME` | 24 hours | 48 hours |
| `sei_sources.yml` | `BLOCK_TIME` | 24 hours | 48 hours |

**Dune source-level config pattern:**

```yaml
sources:
  - name: KAIA_DUNE
    database: KAIA_DUNE
    schema: KAIA
    freshness:
      warn_after: {count: 24, period: hour}
      error_after: {count: 48, period: hour}
    loaded_at_field: BLOCK_TIME
    tables:
      - name: BLOCKS
      - name: LOGS
      - name: TRANSACTIONS
      - name: TRACES
```

**Note:** Dune sources use uppercase table and column names. Verify the exact column name casing in each source.

#### CoinGecko / Dimension Sources (2 files)

| Source File | loaded_at_field | warn_after | error_after |
|------------|----------------|------------|-------------|
| `dim_token_prices_sources.yml` | TBD (audit) | 24 hours | 48 hours |
| `dim_tokens_sources.yml` | TBD (audit) | 24 hours | 48 hours |

These source files point to `LANDING_DATABASE.PROD_LANDING` for CoinGecko JSON data. Audit whether the landing tables have a timestamp column suitable for freshness checks.

#### Equities Sources (6 files)

| Source File | loaded_at_field | warn_after | error_after |
|------------|----------------|------------|-------------|
| `raw_equities_sources.yml` | TBD (audit) | 48 hours | 96 hours |
| `artemis_extraction_sources.yml` | TBD (audit) | 48 hours | 96 hours |
| `capiq_sources.yml` | TBD (audit) | 48 hours | 96 hours |
| `comps_pipeline_sources.yml` | TBD (audit) | 48 hours | 96 hours |
| `cybersyn_sources.yml` | TBD (audit) | 48 hours | 96 hours |
| `massive_sources.yml` | TBD (audit) | 48 hours | 96 hours |

Equities data is batch-loaded and updates less frequently. Use generous thresholds.

#### Legacy Sources (1 file)

| Source File | Action |
|------------|--------|
| `legacy_sources.yml` | Skip -- legacy sources are read-only references to the old dbt project |

### Implementation Order for TD-04

1. **Flipside sources first** (7 files) -- straightforward, `block_timestamp` is guaranteed
2. **Dune sources** (3 files) -- straightforward, `BLOCK_TIME` is standard
3. **Goldsky sources** (12 active files) -- requires per-table audit of available columns
4. **Dimension sources** (2 files) -- audit needed
5. **Equities sources** (6 files) -- audit needed
6. **Skip:** disabled chains (berachain, linea), legacy sources, static landing tables (Optimism genesis)

---

## TD-05: Unique Key Tests

### Current State

The Goldsky-onboarded chains (Ink, Abstract, Celo, Codex, HyperEVM, Plasma, Plume, Soneium, Story, Tempo, Unichain, Worldchain) have good RAW layer uniqueness test coverage -- their `schema.yml` files include `dbt_utils.unique_combination_of_columns` tests. However, Bronze and Gold layers across all chains are largely untested for uniqueness.

**Coverage by layer (approximate):**

| Layer | Models with unique_key | Models with unique test | Gap |
|-------|----------------------|------------------------|-----|
| RAW | ~100 | ~55 (Goldsky chains) | ~45 |
| Bronze | ~100 | ~7 | ~93 |
| Silver | ~54 (most disabled) | ~5 | ~49 (mostly disabled) |
| Gold | ~89 | ~40 | ~49 |

### Priority Order

1. **Gold layer first** (highest consumer impact) -- ~49 models need tests
2. **Bronze layer second** (foundation layer, dupes propagate) -- ~93 models need tests
3. **RAW layer third** (Flipside/Dune chains only) -- ~45 models need tests
4. **Skip disabled Silver models** -- they are deprecated stubs with `select null as deprecated`

### Unique Key Patterns by Fact Type

The `unique_key` definition is already in each model's `{{ config() }}` block. The test must match exactly.

| Fact Type | Typical unique_key | Test columns |
|-----------|-------------------|-------------|
| blocks | `block_number` | `[block_number]` |
| transactions | `transaction_hash` | `[transaction_hash]` |
| events | `[transaction_hash, event_index]` | `[transaction_hash, event_index]` |
| traces | `[transaction_hash, trace_index]` | `[transaction_hash, trace_index]` |

**Note:** Some RAW models use different column names (e.g., `tx_hash` instead of `transaction_hash`, `log_index` instead of `event_index`). Always check the model's actual `unique_key` config.

### Test Pattern

Add `dbt_utils.unique_combination_of_columns` at the model level in `schema.yml`:

**For single-column keys (blocks, transactions):**

```yaml
models:
  - name: gold_ethereum_blocks
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - block_number
          name: gold_blocks_unique_pk
```

**For composite keys (events, traces):**

```yaml
models:
  - name: gold_ethereum_events
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - transaction_hash
            - event_index
          name: gold_events_unique_pk
```

### Naming Convention

Follow the existing pattern from Goldsky RAW schema.yml files:

- `<layer>_<fact_type>_unique_pk` (e.g., `gold_blocks_unique_pk`, `bronze_events_unique_pk`)

This is consistent with existing tests like `raw_blocks_unique_pk`, `raw_transactions_unique_pk` etc.

### Gold Layer Files to Update (~49 models)

Add `unique_combination_of_columns` tests to the Gold `schema.yml` for each chain:

| Chain | Gold schema.yml | Models needing test |
|-------|----------------|---------------------|
| ethereum | `models/chains/evm/ethereum/flipside/gold/schema.yml` | blocks, transactions, events, traces |
| arbitrum | `models/chains/evm/arbitrum/flipside/gold/schema.yml` | blocks, transactions, events, traces |
| optimism | `models/chains/evm/optimism/flipside/gold/schema.yml` | blocks, transactions, events, traces |
| avalanche | `models/chains/evm/avalanche/flipside/gold/schema.yml` | blocks, transactions, events, traces |
| bsc | `models/chains/evm/bsc/flipside/gold/schema.yml` | blocks, transactions, events, traces |
| polygon | `models/chains/evm/polygon/flipside/gold/schema.yml` | blocks, transactions, events, traces |
| kaia | `models/chains/evm/kaia/dune/gold/schema.yml` | blocks, transactions, events, traces |
| sei | `models/chains/evm/sei/dune/gold/schema.yml` | blocks, transactions, events, traces |
| monad | `models/chains/evm/monad/dune/gold/schema.yml` | blocks, transactions, events |
| ink | `models/chains/evm/ink/goldsky/gold/schema.yml` | blocks, transactions, events, traces |
| abstract | `models/chains/evm/abstract/goldsky/gold/schema.yml` | blocks, transactions, events, traces |
| celo | `models/chains/evm/celo/goldsky/gold/schema.yml` | blocks, transactions, events, traces |
| codex | `models/chains/evm/codex/goldsky/gold/schema.yml` | blocks, transactions, events, traces |
| hyperevm | `models/chains/evm/hyperevm/goldsky/gold/schema.yml` | blocks, transactions, events, traces |
| plasma | `models/chains/evm/plasma/goldsky/gold/schema.yml` | blocks, transactions, events, traces |
| plume | `models/chains/evm/plume/goldsky/gold/schema.yml` | blocks, transactions, events, traces |
| soneium | `models/chains/evm/soneium/goldsky/gold/schema.yml` | blocks, transactions, events, traces |
| story | `models/chains/evm/story/goldsky/gold/schema.yml` | blocks, transactions, events, traces |
| tempo | `models/chains/evm/tempo/goldsky/gold/schema.yml` | blocks, transactions, events, traces |
| unichain | `models/chains/evm/unichain/goldsky/gold/schema.yml` | blocks, transactions, events, traces |
| worldchain | `models/chains/evm/worldchain/goldsky/gold/schema.yml` | blocks, transactions, events, traces |

**Also check non-chain Gold models:**
- Dimension Gold models (chains_metadata, protocols, protocol_contracts, coingecko)
- Equities Gold models

### Bronze Layer Files to Update (~93 models)

Same pattern as Gold, but in Bronze `schema.yml` files. Each chain has 4 standard Bronze models (blocks, transactions, events, traces) plus any special models (e.g., Optimism has 4 genesis transfer Bronze models).

**Note:** Optimism Bronze `schema.yml` already has column documentation but no unique tests. Add `unique_combination_of_columns` to each model entry.

### RAW Layer Files to Update (~45 models)

Flipside and Dune RAW models need unique tests added. Goldsky RAW models already have them (Ink, Abstract, etc. have `raw_*_unique_pk` tests).

| Chain | RAW schema.yml | Models needing test |
|-------|---------------|---------------------|
| ethereum | `models/chains/evm/ethereum/flipside/raw/schema.yml` | blocks, events, transactions, traces |
| arbitrum | `models/chains/evm/arbitrum/flipside/raw/schema.yml` | blocks, events, transactions, traces |
| optimism | `models/chains/evm/optimism/flipside/raw/schema.yml` | blocks, events, transactions, traces (+ genesis) |
| avalanche | `models/chains/evm/avalanche/flipside/raw/schema.yml` | blocks, events, transactions, traces |
| bsc | `models/chains/evm/bsc/flipside/raw/schema.yml` | blocks, events, transactions, traces |
| polygon | `models/chains/evm/polygon/flipside/raw/schema.yml` | blocks, events, transactions, traces |
| kaia | `models/chains/evm/kaia/dune/raw/schema.yml` | blocks, events, transactions, traces |
| sei | `models/chains/evm/sei/dune/raw/schema.yml` | blocks, events, transactions, traces |
| monad | `models/chains/evm/monad/dune/raw/schema.yml` | blocks, events, transactions |

**Note on RAW unique_key column names:** Flipside RAW models may use different column names than Bronze/Gold (e.g., `tx_hash` vs `transaction_hash`, `event_index` vs `log_index`). Always verify against the model's actual `{{ config(unique_key=...) }}`.

---

## Implementation Plan

### Step 1: Add Freshness to Flipside Source Files (7 files)

These are the most straightforward because `block_timestamp` is a known column in all Flipside core tables.

For each Flipside source file, add at the source level:

```yaml
freshness:
  warn_after: {count: 12, period: hour}
  error_after: {count: 24, period: hour}
loaded_at_field: block_timestamp
```

**Exception:** `optimism_sources.yml` has two source groups. Only add freshness to `OPTIMISM_FLIPSIDE`, not `OPTIMISM_GENESIS_LANDING`.

### Step 2: Add Freshness to Dune Source Files (3 files)

For each Dune source file, add at the source level:

```yaml
freshness:
  warn_after: {count: 24, period: hour}
  error_after: {count: 48, period: hour}
loaded_at_field: BLOCK_TIME
```

Verify the exact column name casing. Dune uses uppercase table names; the timestamp column may be `BLOCK_TIME`, `block_time`, or `block_timestamp`.

### Step 3: Audit and Add Freshness to Goldsky Source Files (12 active files)

For each Goldsky source file:

1. Query the landing table to check available columns:
   ```sql
   SELECT column_name FROM LANDING_DATABASE.INFORMATION_SCHEMA.COLUMNS
   WHERE table_schema = 'PROD_LANDING' AND table_name = 'RAW_INK_BLOCKS_PARQUET'
   LIMIT 100;
   ```
2. If `load_timestamp_utc_snowpipe` exists, add freshness with that field
3. If no suitable timestamp exists, add a YAML comment explaining why freshness is skipped
4. Skip disabled chains (berachain, linea)

### Step 4: Audit Dimension and Equities Sources (8 files)

Same audit process as Goldsky -- check available columns in the landing tables before adding freshness configs.

### Step 5: Add Unique Tests to Gold Schema.yml Files (~21 files)

For each Gold `schema.yml`, add `dbt_utils.unique_combination_of_columns` to every model that defines a `unique_key` but lacks a unique test.

**Workflow per file:**
1. Read the Gold `schema.yml`
2. For each model, check if a `unique_combination_of_columns` test already exists
3. If not, read the model's SQL file to get the exact `unique_key` from `{{ config() }}`
4. Add the test with the matching columns

### Step 6: Add Unique Tests to Bronze Schema.yml Files (~21 files)

Same as Step 5 but for Bronze layer.

### Step 7: Add Unique Tests to Flipside/Dune RAW Schema.yml Files (~9 files)

Same as Step 5 but for RAW layer. Goldsky RAW files already have these tests.

### Step 8: Validate All New Tests

```bash
cd ~/dbt/nextgen_dbt

# Run freshness checks (dry run)
dbt source freshness

# Run all unique tests on a single chain to validate
dbt test -s models/chains/evm/ethereum/

# Run just the new unique tests across all chains
dbt test -s tag:unique

# Check for false positives (run on a Goldsky chain with known clean data)
dbt test -s models/chains/evm/ink/
```

---

## File Change Summary

| Category | Files | Change |
|----------|-------|--------|
| Flipside source YAML | 7 | Add `freshness` + `loaded_at_field` |
| Dune source YAML | 3 | Add `freshness` + `loaded_at_field` |
| Goldsky source YAML | 10-12 | Add `freshness` where timestamp available, comment where not |
| Dimension source YAML | 2 | Add `freshness` (if audit finds suitable column) |
| Equities source YAML | 6 | Add `freshness` (if audit finds suitable column) |
| Gold schema.yml | ~21 | Add `unique_combination_of_columns` tests |
| Bronze schema.yml | ~21 | Add `unique_combination_of_columns` tests |
| RAW schema.yml (Flipside/Dune) | ~9 | Add `unique_combination_of_columns` tests |
| **Total** | **~50-55** | |

---

## Dependencies

- **None.** This phase only touches source YAML and schema.yml files. It is fully parallel-safe with Phases 1-5 which modify model SQL and dbt_project.yml.
- **No downstream blockers.** Phases 7 and 8 do not depend on this phase.

---

## Verification Checklist

- [ ] `dbt source freshness` runs without errors and reports freshness status for all configured sources
- [ ] Flipside sources show `warn_after: 12h, error_after: 24h`
- [ ] Dune sources show `warn_after: 24h, error_after: 48h`
- [ ] Goldsky sources either have freshness configured or have YAML comments explaining why not
- [ ] Disabled chains (berachain, linea, gnosis) do not have freshness checks
- [ ] Static tables (Optimism genesis landing) do not have freshness checks
- [ ] `dbt test -s models/chains/evm/ethereum/` passes all new unique tests
- [ ] `dbt test -s models/chains/evm/ink/` passes all new unique tests (Goldsky chain)
- [ ] `dbt test -s models/chains/evm/kaia/` passes all new unique tests (Dune chain)
- [ ] No false positives -- all new unique tests pass on current production data
- [ ] Every model with `unique_key` in config has a corresponding `unique_combination_of_columns` test (except disabled Silver models)

---

## What NOT To Do

- **Do NOT add freshness checks to disabled chains** (berachain, linea, gnosis). They have no active data flow and freshness checks would immediately error.
- **Do NOT add `unique` tests (single-column)** where the `unique_key` is composite. Always use `dbt_utils.unique_combination_of_columns` for consistency, even for single-column keys. This makes the pattern uniform and avoids confusion.
- **Do NOT add tests to disabled Silver models.** They contain `select null as deprecated` and any test would fail immediately.
- **Do NOT set freshness thresholds too tight.** Allow for normal provider lag:
  - Flipside: 12h warn / 24h error (not 1h/2h)
  - Dune: 24h warn / 48h error (not 6h/12h)
  - Goldsky: 6h warn / 12h error (near-real-time but allow for pipeline hiccups)
- **Do NOT modify model SQL in this phase.** Only schema.yml and source YAML files. Model SQL changes belong in Phases 1-5.
- **Do NOT add per-table freshness overrides** unless a specific table has a different latency profile than its sibling tables. Use source-level freshness to keep config DRY.
- **Do NOT run `dbt source freshness` against production** during development. Test against dev schema first to avoid polluting production monitoring.
