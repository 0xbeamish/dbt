# EVM Pipeline Bootstrap Guide

> **Audience**: Junior engineer picking up chain onboarding work.
> **Last updated**: 2026-03-16

---

## 1. Background: The Unified EVM Pipeline

Our dbt project processes 28 EVM chains (26 enabled) through a layered architecture:

```
per-chain Gold models (26 enabled, 2 disabled)
        ↓
fact_evm_events (_all layer — UNION ALL)
        ↓
fact_evm_decoded_events (core layer — UDF decoding)
        ↓
fact_evm_token_transfers (core layer — standardization + pricing)
```

**Why unified tables?** 80–90% of downstream analytics (decoded events, token transfers, stablecoin metrics, DEX volumes) are chain-agnostic. A single `fact_evm_events` table with an `artemis_chain_id` column means adding a new chain only requires building the per-chain Gold model and registering it in the config macro — everything downstream processes it automatically.

The chain registry lives in `macros/config/evm_chains_config.sql`. Each chain declares which fact types it supports (`available_facts`) and which are active (`enabled_facts`). To enable a new chain, you move fact types from `available_facts` into `enabled_facts`. No SQL edits required anywhere else.

---

## 2. The Bootstrap Problem

Daily incrementals work great once a chain is established — a 3-day lookback window handles late-arriving data efficiently. The pain is the **initial load**: getting all 26 enabled chains through all three layers for the first time.

Each chain needs to flow through:
1. `fact_evm_events` — UNION ALL of all Gold models (delete+insert)
2. `fact_evm_decoded_events` — UDF decoding via MERGE
3. `fact_evm_token_transfers` — standardization + classification + pricing via MERGE

You can't just `dbt run --select fact_evm_events+` and walk away because:
- Loading 26 chains simultaneously in a single UNION ALL is extremely expensive
- Large chains (ethereum, polygon) can time out or exhaust warehouse credits
- If one chain fails, you need to re-run only that chain, not all 27
- Different chains need different warehouse sizes

**This is a temporary problem.** Once every chain completes its initial load through all layers, daily incrementals handle everything. The bootstrap script is a one-time tool.

---

## 3. Microbatch Evaluation

We evaluated dbt's microbatch strategy (available since dbt Core v1.9) as a potential solution. **It is not the right tool for this problem.** Here's why:

### What microbatch does

Microbatch splits an incremental model into time-based batches using an `event_time` column. Each batch is atomic, idempotent, and can be retried independently. On Snowflake, it uses delete+insert under the hood and supports parallel execution via `concurrent_batches=true`.

### Why it doesn't fit unified EVM tables

| Issue | Detail |
|-------|--------|
| **Wrong dimension** | Microbatch only partitions by time. Our bottleneck is 26 chains in a single UNION ALL — a categorical dimension microbatch doesn't support. Each time batch would still UNION all 26 chains. |
| **TIMESTAMP_NTZ silent failure** | Microbatch injects `TO_TIMESTAMP_TZ()` predicates. If `block_date` is DATE or TIMESTAMP_NTZ (Snowflake's default), predicates silently fail — causing data duplication, not errors. This is tracked in dbt-adapters issue #1214, still open. |
| **`{{ this }}` blocks parallelism** | `build_evm_union_all_sql` queries `{{ this }}` (the target table) to detect new chains. This self-reference forces sequential batch execution, eliminating microbatch's main performance benefit. |
| **Upstream full scans** | Per-chain Gold models don't have `event_time` configured. Without it, dbt performs full table scans per batch on every upstream model. |
| **Macro interaction risk** | The UNION ALL is macro-generated; microbatch auto-filtering may not propagate correctly through our custom macros. |

### Where microbatch could work

At the per-chain Gold layer (e.g., `gold_ethereum_events`), which has a single upstream, clear `event_time`, and no `{{ this }}` complications. Deprioritized since daily incrementals already work fine at that layer.

### Precedent

We already use microbatch in production for 3 Meteora models, with a dedicated Dagster function (`microbatch_open_source_snowflake_dbt_assets`) using `DailyPartitionsDefinition`. So our dbt version supports it — it's just not suited for the unified tables.

---

## 4. The Solution: Per-Chain Iteration

Instead of trying to make dbt handle the chain dimension natively, we iterate externally — one chain at a time through all three layers — using existing dbt vars:

```bash
dbt run --select fact_evm_events \
    --vars '{"only_run_chains": ["arbitrum"], "fully_backfill_chains": ["arbitrum"]}'

dbt run --select fact_evm_decoded_events \
    --vars '{"fully_backfill_chains": ["arbitrum"]}'

dbt run --select fact_evm_token_transfers \
    --vars '{"fully_backfill_chains": ["arbitrum"]}'
```

This gives us per-chain control over warehouse sizing, failure isolation, and progress tracking.

---

## 5. How the Vars Work Together

### `only_run_chains`

**Where it's used**: `_all` layer only (`fact_evm_events`)

When set, `build_evm_union_all_sql` filters the UNION ALL to include **only** the listed chains. Instead of generating 27 SELECT...UNION ALL statements, it generates one. This is the primary mechanism for scoping the `_all` layer to a single chain.

It also feeds into the DELETE predicate (`build_chain_date_pred_filter`) as an AND clause, enabling Snowflake partition pruning on the target table's clustering key:

```sql
-- Generated predicate with only_run_chains=["arbitrum"]
(dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date)
 OR dbt_internal_dest.chain IN ('arbitrum'))
AND dbt_internal_dest.chain IN ('arbitrum')
```

### `fully_backfill_chains`

**Where it's used**: All three layers

Forces listed chains to load **all historical data** instead of just the lookback window:

- **`_all` layer**: `build_evm_union_all_sql` generates `WHERE 1=1` (full load) instead of a date filter for these chains. The DELETE predicate adds an OR clause to ensure the target table's partitions for that chain are scoped correctly.
- **Core layers**: `build_chain_event_date_cte_filter` generates an OR clause that includes all data for the backfill chain, bypassing the lookback window.

### `detect_new_chains`

**Where it's used**: Core layers only (`fact_evm_decoded_events`, `fact_evm_token_transfers`)

The core models call `build_chain_event_date_cte_filter` with `detect_new_chains=true`. At compile time, this macro queries `{{ this }}` to find which chains already exist in the target table. Any chain present in the upstream but missing from the target gets a full historical load automatically.

**This means**: For core layers, you often only need `fully_backfill_chains` — the model auto-detects new chains. But setting `fully_backfill_chains` ensures a full reload even if the chain already has partial data in the target.

### How they combine for bootstrap

| Layer | Model | Vars needed | Why |
|-------|-------|-------------|-----|
| `_all` | `fact_evm_events` | `only_run_chains` + `fully_backfill_chains` | Scope UNION ALL to one chain AND force full load |
| Core | `fact_evm_decoded_events` | `fully_backfill_chains` | `detect_new_chains` handles detection; backfill ensures full reprocess |
| Core | `fact_evm_token_transfers` | `fully_backfill_chains` | Same as decoded_events |

### `override_warehouse`

**Where it's used**: All layers (via `dynamic_warehouse_prehook`)

Bypasses the automatic warehouse selection logic entirely. Normally:
- Incremental runs → small warehouse
- Full refresh → large warehouse

With `override_warehouse` set, the pre-hook emits `USE WAREHOUSE <override>` regardless of run mode. This lets the runner script assign appropriately-sized warehouses per chain group.

---

## 6. Run Groups and Warehouse Overrides

The runner script (`run_evm_chains.sh`) organizes chains into three groups based on data volume:

### Large chains

```bash
LARGE_CHAINS=("ethereum")
LARGE_WAREHOUSE="NEXTGEN_EVM_3XL"
```

Ethereum has the most data by far. Gets its own dedicated oversized warehouse. May need year-by-year chunking (see section 8).

### Medium chains

```bash
MEDIUM_CHAINS=("polygon" "bsc" "arbitrum" "base" "optimism" "avalanche")
MEDIUM_WAREHOUSE=""  # empty = use default dynamic sizing
```

High-volume L1s and L2s. Default dynamic sizing (NEXTGEN_EVM_LARGE for incremental, NEXTGEN_EVM_2XL for full refresh) is usually sufficient.

### Small chains

```bash
SMALL_CHAINS=("abstract" "berachain" "celo" "codex" "hyperevm" "ink" "kaia" "linea" "monad" "plasma" "plume" "sei" "soneium" "sonic" "story" "tempo" "tron" "unichain" "worldchain" "zksync")
SMALL_WAREHOUSE=""  # empty = use default dynamic sizing
```

Lower-volume chains. Default sizing works fine.

### Customizing groups

Edit the arrays at the top of the script. A chain should appear in exactly one group. The script validates this at startup.

---

## 7. Using the Runner Script

### Prerequisites

- dbt CLI installed and configured (`profiles.yml` with Snowflake connection)
- Working directory: `nextgen_dbt/`
- Snowflake warehouses exist (the script doesn't create them)

### Dry-run mode (always start here)

```bash
bash documentation/run_evm_chains.sh --dry-run
```

This prints every `dbt run` command that would execute, without running anything. Review the commands to verify:
- Correct chains in each group
- Correct vars JSON
- Correct warehouse overrides

### Full run

```bash
bash documentation/run_evm_chains.sh
```

Processes each group sequentially (large → medium → small). Within each group, chains run sequentially through all three layers. If a chain fails on a layer, the script logs the failure and moves to the next chain.

### Running a specific group

```bash
bash documentation/run_evm_chains.sh --group small
```

### Running a specific chain

```bash
bash documentation/run_evm_chains.sh --chain arbitrum
```

### Logs

Each run creates a log directory under `documentation/logs/<timestamp>/`:
- `<chain>_evm_facts.log` — `fact_evm_events` output
- `<chain>_decoded_events.log` — `fact_evm_decoded_events` output
- `<chain>_token_transfers.log` — `fact_evm_token_transfers` output
- `summary.log` — final pass/fail report

---

## 8. The `backfill_year` Option (Future)

For ethereum-scale chains where loading all history in one shot would time out or exhaust credits, we've designed a year-by-year chunking approach. **This is not yet implemented in the dbt macros** — the runner script includes the structure but the macro changes below are required first.

### Design

```bash
for year in 2015 2016 2017 ... 2026; do
    dbt run --select fact_evm_events \
        --vars '{"only_run_chains": ["ethereum"], "fully_backfill_chains": ["ethereum"], "backfill_year": '$year'}'
done
```

### Required macro changes (not yet implemented)

1. **`build_evm_union_all_sql.sql`**: When `backfill_year` is set, add `AND YEAR(block_date) = {{ var('backfill_year') }}` to the CTE filter for backfill chains.
2. **`build_chain_date_pred_filter.sql`**: Scope the DELETE predicate to the specified year: `AND YEAR(dbt_internal_dest.block_date) = {{ var('backfill_year') }}`.
3. Default: `null` (no year filter) — preserves existing behavior.

### When to implement

Only if ethereum's full load consistently times out with the 3XL warehouse. Try the straightforward full load first.

---

## 9. Future Orchestration: When to Consider Dagster

The shell script is the right tool for a one-time bootstrap. But if we find ourselves needing per-chain orchestration regularly, here's the Dagster path:

### Dagster Static Partitions by Chain

```python
chain_partitions = StaticPartitionsDefinition(
    [c["name"] for c in evm_chains_config()]
)
```

Each partition = one chain. Dagster UI shows per-chain status, retries, and history. Good ROI if we onboard chains frequently.

### What we evaluated and deprioritized

| Approach | Why not (for now) |
|----------|-------------------|
| Dagster MultiPartitions (chain x time) | Huge partition space (26 chains x 1000+ days), overkill |
| Simple loop op in Dagster | No per-chain visibility in Dagster UI |
| Custom Jinja loop inside the model | Fragile, hard to debug, impossible to parallelize |

### When the script stops being enough

- Onboarding more than ~5 chains per quarter
- Needing automated retry/alerting for bootstrap failures
- Wanting per-chain partition visibility in the Dagster UI for daily runs

---

## 10. Key File Reference

| File | Role |
|------|------|
| `macros/config/evm_chains_config.sql` | Chain registry — 28 chains (26 enabled) with enabled fact types |
| `macros/sql_operations/build_evm_union_all_sql.sql` | UNION ALL generator with chain filtering and new chain detection |
| `macros/incremental/build_chain_date_pred_filter.sql` | DELETE predicate scoped by chain + date (for `_all` layer) |
| `macros/incremental/build_chain_date_cte_filter.sql` | Source CTE filter with lookback window (for `_all` layer) |
| `macros/incremental/build_chain_event_date_pred_filter.sql` | DELETE predicate for core layer (chain + event + date) |
| `macros/incremental/build_chain_event_date_cte_filter.sql` | Source CTE filter for core layer with `detect_new_chains` |
| `macros/warehouse/dynamic_warehouse_prehook.sql` | Dynamic warehouse selection with `override_warehouse` support |
| `models/chains/evm/_all/fact_evm_events.sql` | Unified events — delete+insert, uses `only_run_chains` + `fully_backfill_chains` |
| `models/core/evm/fact_evm_decoded_events.sql` | Decoded events — MERGE, `detect_new_chains=true` |
| `models/core/evm/fact_evm_token_transfers.sql` | Token transfers — MERGE, `detect_new_chains=true` |
| `dbt_project.yml` (vars section) | Default values for `fully_backfill_chains`, `only_run_chains` (`override_warehouse` is used via `var()` but not declared in dbt_project.yml) |

---

## 11. Step-by-Step: Adding a New Chain

1. **Build the per-chain Gold model** (e.g., `gold_newchain_events.sql`) following existing patterns.
2. **Register in `evm_chains_config.sql`**: Add entry with `enabled_facts: []` initially.
3. **Test the Gold model**: `dbt run --select gold_newchain_events`
4. **Enable the chain**: Move fact types into `enabled_facts`.
5. **Bootstrap with the runner script**:
   ```bash
   # Add "newchain" to the appropriate group in run_evm_chains.sh
   # Then run just that chain:
   bash documentation/run_evm_chains.sh --chain newchain
   ```
6. **Verify**: Check `GOLD.EVM.fact_events` for the chain's data, then `CORE.EVM.decoded_events` and `CORE.EVM.token_transfers`.
7. **Done**: Daily incrementals pick up the chain automatically from here.
