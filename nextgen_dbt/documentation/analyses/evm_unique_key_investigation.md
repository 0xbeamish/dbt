# EVM Unique Key Investigation: Duplicate tx_hash in Flipside Source Data

**Date:** 2026-03-12
**Status:** RESOLVED (delete duplicate row from Flipside source; deploy unique key tests)
**Severity:** P1 (blocked backfill operations)
**Triggered by:** Snowflake MERGE error 100090 during `only_run_chains: [arbitrum, base]` / `fully_backfill_chains: [arbitrum, base]` backfill run

---

## Root Cause

**Flipside source data contains duplicate `tx_hash` values at different block numbers.**

Example from `ARBITRUM_FLIPSIDE.CORE.FACT_TRANSACTIONS`:
- Hash: `0xf135954c7b2a17c094f917fff69aa215fa9af86443e55f167e701e39afa5ff0f`
- Appears at block 15,458,948 AND block 15,458,950
- Same timestamp (`2022-06-23T03:31:06`), same `from_address`, `to_address`, `tx_fee` -- identical except `block_number`

### How This Causes Errors

Snowflake's `MERGE` statement does not enforce `unique_key` constraints. Behavior depends on batch timing:

| Scenario | Result |
|----------|--------|
| Both duplicate rows in same MERGE batch | **Error 100090** -- Snowflake cannot resolve which row to update when the MERGE key matches multiple source rows |
| Duplicate rows arrive in different batches | **Silent accumulation** -- second row inserts as a new record because the first row's key already exists but the MERGE processes them independently |

During normal incremental loads, duplicates typically arrive in different batches (processed by date range), so they accumulate silently. During backfill (`fully_backfill_chains`), the entire history enters a single batch, surfacing the conflict as error 100090.

### Resolution

Flipside confirmed the duplicate row is a source data issue. **Resolution: delete the erroneous row from Flipside source.** This is the path of least resistance vs. adding QUALIFY dedup at our RAW layer (which would require determining which `block_number` is canonical).

---

## Dedup Coverage Matrix

RAW layer `QUALIFY ROW_NUMBER()` dedup by provider:

| Provider | Chains | Has QUALIFY Dedup | Notes |
|----------|--------|-------------------|-------|
| **Goldsky** | abstract, berachain, celo, codex, hyperevm, ink, linea, plasma, plume, soneium, story, tempo, unichain, worldchain (+ celo_l1 historical) | **YES** (15 models) | Partitions on `transaction_hash`, orders by `block_timestamp DESC`, keeps latest |
| **Flipside** | arbitrum, avalanche, base, bsc, ethereum, gnosis, optimism, polygon | **NO** (8 chains) | Relies on Flipside upstream dedup -- but Arbitrum proves this assumption can fail |
| **Dune** | kaia, monad, sei, sonic, zksync | **NO** (5 chains) | Relies on Dune upstream dedup |
| **SonarX** | tron | **NO** (1 chain) | Relies on SonarX upstream dedup |

**Key insight:** Goldsky chains are protected by QUALIFY dedup at RAW. Flipside, Dune, and SonarX chains trust upstream providers to deliver deduplicated data. The Arbitrum incident proves this trust model has exceptions.

**Recommendation:** Do NOT add QUALIFY dedup to Flipside/Dune/SonarX RAW layers proactively. The root cause here is a Flipside source data bug (same tx at two different blocks), not a systemic dedup gap. Adding QUALIFY would mask future source data issues and require choosing a canonical row without knowing which block_number is correct. Instead, rely on unique key tests (below) to detect duplicates, and escalate to the provider.

---

## Unique Key Test Coverage Matrix (Transactions)

`- unique:` test on `transaction_hash` in Gold schema.yml:

### Chains WITH unique test (8/28)

| Chain | Provider | Warehouse Override |
|-------|----------|--------------------|
| base | Flipside | `NEXTGEN_BASE_2XL` |
| celo | Goldsky | `NEXTGEN_CELO_XL` |
| kaia | Dune | `NEXTGEN_KAIA_XL` |
| monad | Dune | none (model default) |
| sei | Dune | `NEXTGEN_SEI_XL` |
| sonic | Dune | none (model default) |
| tron | SonarX | `NEXTGEN_TRON_2XL` |
| zksync | Dune | none (model default) |

### Chains WITHOUT unique test (20/28)

| Chain | Provider | Schema File | Recommended Warehouse |
|-------|----------|-------------|----------------------|
| abstract | Goldsky | `abstract/goldsky/gold/schema.yml` | none (model default) |
| arbitrum | Flipside | `arbitrum/flipside/gold/schema.yml` | `NEXTGEN_ARBITRUM_XL` |
| avalanche | Flipside | `avalanche/flipside/gold/schema.yml` | `NEXTGEN_AVALANCHE_XL` |
| berachain | Goldsky | `berachain/goldsky/gold/schema.yml` | none (model default) |
| bsc | Flipside | `bsc/flipside/gold/schema.yml` | `NEXTGEN_BSC_2XL` |
| codex | Goldsky | `codex/goldsky/gold/schema.yml` | none (model default) |
| ethereum | Flipside | `ethereum/flipside/gold/schema.yml` | `NEXTGEN_ETHEREUM_XL` |
| gnosis | Flipside | `gnosis/flipside/gold/schema.yml` | none (model default) |
| hyperevm | Goldsky | `hyperevm/goldsky/gold/schema.yml` | none (model default) |
| ink | Goldsky | `ink/goldsky/gold/schema.yml` | none (model default) |
| linea | Goldsky | `linea/goldsky/gold/schema.yml` | none (model default) |
| optimism | Flipside | `optimism/flipside/gold/schema.yml` | `NEXTGEN_OPTIMISM_XL` |
| plasma | Goldsky | `plasma/goldsky/gold/schema.yml` | none (model default) |
| plume | Goldsky | `plume/goldsky/gold/schema.yml` | none (model default) |
| polygon | Flipside | `polygon/flipside/gold/schema.yml` | `NEXTGEN_POLYGON_2XL` |
| soneium | Goldsky | `soneium/goldsky/gold/schema.yml` | `NEXTGEN_SONEIUM_XL` |
| story | Goldsky | `story/goldsky/gold/schema.yml` | none (model default) |
| tempo | Goldsky | `tempo/goldsky/gold/schema.yml` | none (model default) |
| unichain | Goldsky | `unichain/goldsky/gold/schema.yml` | none (model default) |
| worldchain | Goldsky | `worldchain/goldsky/gold/schema.yml` | `NEXTGEN_WORLDCHAIN_XL` |

**Recommended warehouse:** Match the existing `snowflake_warehouse` used by the chain's `dbt_utils.equal_rowcount` test on the transactions model. Chains without an existing warehouse override use the model's default warehouse (set via `dynamic_warehouse_prehook`). For the unique test, chains with no override can use the simple `- unique` form (no config block needed) since the model default warehouse is adequate for a `SELECT transaction_hash, COUNT(*)` scan. Chains with an explicit warehouse override should include it to ensure the test runs on appropriately sized compute.

---

## Unified Model Test Coverage

**Current state:** Zero tests exist for the unified EVM models. No `schema.yml` exists at `nextgen_dbt/models/chains/evm/_all/`.

### Planned Tests

| Model | Unique Key | Test Type |
|-------|-----------|-----------|
| `fact_evm_transactions` | `(transaction_hash, artemis_chain_id)` | `dbt_utils.unique_combination_of_columns` |
| `fact_evm_blocks` | `(block_number, artemis_chain_id)` | `dbt_utils.unique_combination_of_columns` |
| `fact_evm_events` | `(transaction_hash, event_index, artemis_chain_id)` | `dbt_utils.unique_combination_of_columns` |
| `fact_evm_traces` | `(transaction_hash, trace_index, artemis_chain_id)` | `dbt_utils.unique_combination_of_columns` |

These use compound keys because the unified models UNION ALL across chains -- `transaction_hash` alone is not unique across chains (different chains can have the same hash).

---

## Other Fact Types (blocks, events, traces) -- Deferred

Unique key tests for Gold blocks (`block_number`), events (`transaction_hash + event_index`), and traces (`transaction_hash + trace_index`) are currently sparse:

| Fact Type | Chains with unique test | Chains without |
|-----------|------------------------|----------------|
| Blocks (`block_number`) | base, celo, tron (3) | 25 chains |
| Events (compound key) | none (0) | 28 chains |
| Traces (compound key) | none (0) | 28 chains |

Events and traces require `dbt_utils.unique_combination_of_columns` at the model level (not column-level `- unique`). This is more invasive and deferred to a follow-up PR. The unified model tests (above) provide coverage at the aggregate level in the meantime.

---

## Ad-Hoc Investigation Queries

Use these to check for duplicate `tx_hash` in source tables and Gold production tables. **All source table queries require MEDIUM+ warehouse.**

### Flipside Source Duplicate Scan (8 chains)

```sql
-- Replace TABLE_REF with each chain's source table
-- Pattern: check for tx_hash appearing at multiple block_numbers
SELECT
    tx_hash,
    COUNT(*) AS row_count,
    COUNT(DISTINCT block_number) AS distinct_blocks,
    MIN(block_number) AS min_block,
    MAX(block_number) AS max_block,
    MIN(block_timestamp) AS min_ts,
    MAX(block_timestamp) AS max_ts
FROM <TABLE_REF>
GROUP BY tx_hash
HAVING COUNT(*) > 1
ORDER BY row_count DESC
LIMIT 20;
```

| Chain | Source Table |
|-------|-------------|
| arbitrum | `ARBITRUM_FLIPSIDE.CORE.FACT_TRANSACTIONS` |
| avalanche | `AVALANCHE_FLIPSIDE.CORE.FACT_TRANSACTIONS` |
| base | `BASE_FLIPSIDE.CORE.FACT_TRANSACTIONS` |
| bsc | `BSC_FLIPSIDE.CORE.FACT_TRANSACTIONS` |
| ethereum | `ETHEREUM_FLIPSIDE.CORE.FACT_TRANSACTIONS` |
| gnosis | `GNOSIS_FLIPSIDE.CORE.FACT_TRANSACTIONS` |
| optimism | `OPTIMISM_FLIPSIDE.CORE.FACT_TRANSACTIONS` |
| polygon | `POLYGON_FLIPSIDE.CORE.FACT_TRANSACTIONS` |

### Dune Source Duplicate Scan (5 chains)

Same query pattern, different table naming:

| Chain | Source Table |
|-------|-------------|
| kaia | `ZKSYNC_DUNE.KAIA.TRANSACTIONS` |
| monad | `ZKSYNC_DUNE.MONAD.TRANSACTIONS` |
| sei | `ZKSYNC_DUNE.SEI.TRANSACTIONS` |
| sonic | `ZKSYNC_DUNE.SONIC.TRANSACTIONS` |
| zksync | `ZKSYNC_DUNE.ZKSYNC.TRANSACTIONS` |

**Note:** Dune sources share the `ZKSYNC_DUNE` database with chain-specific schemas.

### Gold Production Duplicate Check (all 28 chains)

Check if duplicates have already leaked into Gold production tables:

```sql
-- Replace <CHAIN> with uppercase chain name
SELECT
    transaction_hash,
    COUNT(*) AS cnt
FROM GOLD.<CHAIN>.FACT_TRANSACTIONS
GROUP BY transaction_hash
HAVING COUNT(*) > 1
ORDER BY cnt DESC
LIMIT 20;
```

| Chain | Gold Table |
|-------|-----------|
| abstract | `GOLD.ABSTRACT.FACT_TRANSACTIONS` |
| arbitrum | `GOLD.ARBITRUM.FACT_TRANSACTIONS` |
| avalanche | `GOLD.AVALANCHE.FACT_TRANSACTIONS` |
| base | `GOLD.BASE.FACT_TRANSACTIONS` |
| berachain | `GOLD.BERACHAIN.FACT_TRANSACTIONS` |
| bsc | `GOLD.BSC.FACT_TRANSACTIONS` |
| celo | `GOLD.CELO.FACT_TRANSACTIONS` |
| codex | `GOLD.CODEX.FACT_TRANSACTIONS` |
| ethereum | `GOLD.ETHEREUM.FACT_TRANSACTIONS` |
| gnosis | `GOLD.GNOSIS.FACT_TRANSACTIONS` |
| hyperevm | `GOLD.HYPEREVM.FACT_TRANSACTIONS` |
| ink | `GOLD.INK.FACT_TRANSACTIONS` |
| kaia | `GOLD.KAIA.FACT_TRANSACTIONS` |
| linea | `GOLD.LINEA.FACT_TRANSACTIONS` |
| monad | `GOLD.MONAD.FACT_TRANSACTIONS` |
| optimism | `GOLD.OPTIMISM.FACT_TRANSACTIONS` |
| plasma | `GOLD.PLASMA.FACT_TRANSACTIONS` |
| plume | `GOLD.PLUME.FACT_TRANSACTIONS` |
| polygon | `GOLD.POLYGON.FACT_TRANSACTIONS` |
| sei | `GOLD.SEI.FACT_TRANSACTIONS` |
| soneium | `GOLD.SONEIUM.FACT_TRANSACTIONS` |
| sonic | `GOLD.SONIC.FACT_TRANSACTIONS` |
| story | `GOLD.STORY.FACT_TRANSACTIONS` |
| tempo | `GOLD.TEMPO.FACT_TRANSACTIONS` |
| tron | `GOLD.TRON.FACT_TRANSACTIONS` |
| unichain | `GOLD.UNICHAIN.FACT_TRANSACTIONS` |
| worldchain | `GOLD.WORLDCHAIN.FACT_TRANSACTIONS` |
| zksync | `GOLD.ZKSYNC.FACT_TRANSACTIONS` |

---

## Planned Deployment: Unique Key Tests

### Phase 1: Gold Per-Chain Transaction Tests (20 chains)

Add `- unique:` test on `transaction_hash` column in each chain's `gold_<chain>_transactions` model in `schema.yml`.

**Pattern (with warehouse override):**
```yaml
      - name: transaction_hash
        description: "Unique 66-character identifier for the transaction (0x + 64 hex chars)"
        data_type: varchar(16777216)
        tests:
          - unique:
              config:
                snowflake_warehouse: NEXTGEN_<CHAIN>_<SIZE>
          - not_null
```

**Pattern (without warehouse override -- smaller chains using model default):**
```yaml
      - name: transaction_hash
        description: "..."
        data_type: varchar(16777216)
        tests:
          - unique
          - not_null
```

**Files to edit (20):**

| Chain | Schema File (relative to `nextgen_dbt/models/chains/evm/`) | Warehouse Override |
|-------|-------------------------------------------------------------|-------------------|
| abstract | `abstract/goldsky/gold/schema.yml` | none |
| arbitrum | `arbitrum/flipside/gold/schema.yml` | `NEXTGEN_ARBITRUM_XL` |
| avalanche | `avalanche/flipside/gold/schema.yml` | `NEXTGEN_AVALANCHE_XL` |
| berachain | `berachain/goldsky/gold/schema.yml` | none |
| bsc | `bsc/flipside/gold/schema.yml` | `NEXTGEN_BSC_2XL` |
| codex | `codex/goldsky/gold/schema.yml` | none |
| ethereum | `ethereum/flipside/gold/schema.yml` | `NEXTGEN_ETHEREUM_XL` |
| gnosis | `gnosis/flipside/gold/schema.yml` | none |
| hyperevm | `hyperevm/goldsky/gold/schema.yml` | none |
| ink | `ink/goldsky/gold/schema.yml` | none |
| linea | `linea/goldsky/gold/schema.yml` | none |
| optimism | `optimism/flipside/gold/schema.yml` | `NEXTGEN_OPTIMISM_XL` |
| plasma | `plasma/goldsky/gold/schema.yml` | none |
| plume | `plume/goldsky/gold/schema.yml` | none |
| polygon | `polygon/flipside/gold/schema.yml` | `NEXTGEN_POLYGON_2XL` |
| soneium | `soneium/goldsky/gold/schema.yml` | `NEXTGEN_SONEIUM_XL` |
| story | `story/goldsky/gold/schema.yml` | none |
| tempo | `tempo/goldsky/gold/schema.yml` | none |
| unichain | `unichain/goldsky/gold/schema.yml` | none |
| worldchain | `worldchain/goldsky/gold/schema.yml` | `NEXTGEN_WORLDCHAIN_XL` |

**Note:** Arbitrum's test will fail until the Flipside duplicate row is deleted. This is intentional -- the test catches the known issue.

### Phase 2: Unified Model Tests

Create `nextgen_dbt/models/chains/evm/_all/schema.yml` with `dbt_utils.unique_combination_of_columns` tests on compound keys for all 4 unified models.

### Phase 3: Other Fact Types (Deferred)

Extend unique key tests to Gold blocks, events, and traces per-chain. Deferred to a follow-up PR -- compound key tests for events/traces require `dbt_utils.unique_combination_of_columns` at the model level, which is more invasive than column-level `- unique`. The unified model tests in Phase 2 provide aggregate coverage in the interim.

---

## Verification Plan

After deploying the tests:

1. **Compile check:** `cd ~/dbt/nextgen_dbt && dbt compile -s tag:evm_facts` -- verifies schema.yml parses correctly
2. **Test a known-good chain:** `dbt test -s gold_base_transactions` -- should PASS
3. **Test Arbitrum:** `dbt test -s gold_arbitrum_transactions` -- expected to FAIL until Flipside duplicate is resolved
4. **Test unified models:** `dbt test -s fact_evm_transactions` -- verifies compound key uniqueness
