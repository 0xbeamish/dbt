# Worked Example — STABLE chain schema drift, 2026-05-25

Concrete instance of the cascade-refresh-stale-chain skill. Names + dates are kept here so `SKILL.md` stays system-agnostic. Refer back to `SKILL.md` for the generic procedure; this file documents how that procedure maps onto a real incident.

## Trigger event

dbt PR [#5088](https://github.com/Artemis-xyz/dbt/pull/5088) — "feat(evm): add vm_type and source_system to EVM transactions gold schema" — merged 2026-05-24 19:15 UTC by Chris Rogers. The PR added two columns to `gold_schema()['evm']['transactions']`:

- `vm_type`
- `source_system`

Pre-merge column count for that slot was 24. Post-merge: 26.

## Failure

Dagster Cloud run [c7cf46dd-758f-43c3-badd-e3da3aee850b](https://artemis.dagster.cloud/prod/runs/c7cf46dd-758f-43c3-badd-e3da3aee850b) — `daily_nextgen_evm_all_job`, started 2026-05-25 02:42 UTC, FAILURE at 03:03 UTC. Step `open_source_snowflake_nextgen_dbt_assets` errored on the unified consumer:

```
4 of 5 ERROR creating sql incremental model GOLD.EVM.fact_transactions ........ [ERROR in 8.69s]

Failure in model fact_evm_transactions (models/chains/evm/_all/fact_evm_transactions.sql)
  Database Error in model fact_evm_transactions (models/chains/evm/_all/fact_evm_transactions.sql)
  001789 (42601): SQL compilation error:
  invalid number of result columns for set operator input branches,
  expected 27, got 25 in branch 29
```

Previous SUCCESS of `daily_nextgen_evm_all_job` was 2026-05-24 02:26 UTC — i.e., the failing run was the first post-#5088 attempt. Reproducible.

## Diagnostic walkthrough — mapping the skill steps to evidence

### Step 1 — Map branch index to chain

The `transactions` slice of `evm_chains_config()` at the failing-run commit, filtered to chains with `'transactions' in enabled_facts` and preserving config order, listed 29 active chains. Position 29 = `stable`.

### Step 2 — Confirm column-count delta

```sql
SELECT table_schema, COUNT(*) AS n_cols
FROM GOLD.INFORMATION_SCHEMA.COLUMNS
WHERE table_name = 'FACT_TRANSACTIONS' AND table_catalog = 'GOLD'
GROUP BY table_schema
ORDER BY n_cols DESC LIMIT 50;
```

Result: 27 active EVM-side chains had 26 cols each (ARBITRUM, BASE, MONAD, TEMPO, KATANA, UNICHAIN, PLUME, …). GNOSIS (disabled) had 44 (pre-refactor wide schema, frozen). STABLE had 24. Other 27 had 26.

The unified UNION ALL emits `select *, _dbt_load_type from ref(...)` per branch — so the expected branch shape is `source_col_count + 1`. Confirmed:

- Branches 1–28: 26 + 1 = 27 cols → matches "expected 27".
- Branch 29 (stable): 24 + 1 = 25 cols → matches "got 25".

### Step 3 — Confirm the missing columns

```sql
SELECT column_name
FROM GOLD.INFORMATION_SCHEMA.COLUMNS
WHERE table_catalog = 'GOLD' AND table_schema = 'STABLE' AND table_name = 'FACT_TRANSACTIONS'
  AND column_name IN ('VM_TYPE','SOURCE_SYSTEM');
```

Pre-recovery: 0 rows. Post-#5088 `gold_schema()['evm']['transactions']` listed both `vm_type` and `source_system`; STABLE's stored view definition listed neither. Exact rollover gap.

### Step 4 — Confirm staleness via `LAST_ALTERED`

```sql
SELECT table_schema, last_altered
FROM GOLD.INFORMATION_SCHEMA.TABLES
WHERE table_name = 'FACT_TRANSACTIONS' AND table_catalog = 'GOLD' AND table_schema = 'STABLE';
```

Result: `2026-04-14 11:09:52` — the day STABLE was first onboarded (dbt commit `cfd4ecd4b` — "Add Stable mainnet nextgen EVM pipeline (#3677)"). No materialization since. All other active chains showed `2026-05-24` (post-#5088 daily refresh).

### Step 5 — Confirm the orchestration gap

```bash
grep -c "daily_nextgen_.*_job =" gokustats-back-end/artemis_dagster/jobs/nextgen_transform_jobs/chain_jobs.py
# 32

grep "daily_nextgen_stable_job" gokustats-back-end/artemis_dagster/jobs/nextgen_transform_jobs/chain_jobs.py
# (no match)
```

32 per-chain nextgen jobs exist. None of them is `daily_nextgen_stable_job`. STABLE has been an orphan since onboarding — enabled in `evm_chains_config()`, full per-chain pipeline (RAW → Bronze → Silver → Gold) committed, but no daily Dagster job to materialize the Gold views.

This is the true root cause. The schema-drift failure on 2026-05-25 was the first widening of `gold_schema()['evm']['transactions']` after onboarding that exposed it.

## Recovery — actually fired

### Action 1 — per-chain Gold view refresh, 2026-05-25 07:04 UTC

All three `gold_stable_*` models are `materialized="view"` (see `nextgen_dbt/models/chains/evm/stable/goldsky/gold/gold_stable_transactions.sql:4`), so the recovery is a cheap CREATE OR REPLACE on each:

```bash
cd nextgen_dbt && dbt run \
    --select gold_stable_blocks gold_stable_events gold_stable_transactions \
    --target prod
```

Output:

```
1 of 3 START sql view model GOLD.STABLE.fact_blocks ............................ [RUN]
2 of 3 START sql view model GOLD.STABLE.fact_events ............................ [RUN]
3 of 3 START sql view model GOLD.STABLE.fact_transactions ...................... [RUN]
1 of 3 OK created sql view model GOLD.STABLE.fact_blocks ....................... [SUCCESS 1 in 3.93s]
2 of 3 OK created sql view model GOLD.STABLE.fact_events ....................... [SUCCESS 1 in 3.93s]
3 of 3 OK created sql view model GOLD.STABLE.fact_transactions ................. [SUCCESS 1 in 4.36s]
Done. PASS=4 WARN=0 ERROR=0 SKIP=0 NO-OP=0 TOTAL=4
```

Total wall time: ~60s including the `on-run-start` hook. Zero data movement (view DDL only).

### Post-action verification — STABLE FACT_TRANSACTIONS

```sql
SELECT COUNT(*) AS n_cols
FROM GOLD.INFORMATION_SCHEMA.COLUMNS
WHERE table_catalog = 'GOLD' AND table_schema = 'STABLE' AND table_name = 'FACT_TRANSACTIONS';
-- n_cols = 26 (was 24)

SELECT column_name
FROM GOLD.INFORMATION_SCHEMA.COLUMNS
WHERE table_catalog = 'GOLD' AND table_schema = 'STABLE' AND table_name = 'FACT_TRANSACTIONS'
  AND column_name IN ('VM_TYPE','SOURCE_SYSTEM');
-- VM_TYPE
-- SOURCE_SYSTEM

SELECT last_altered FROM GOLD.INFORMATION_SCHEMA.TABLES
WHERE table_catalog = 'GOLD' AND table_schema = 'STABLE' AND table_name = 'FACT_TRANSACTIONS';
-- 2026-05-25 07:04:51 (was 2026-04-14 11:09:52)
```

All three diagnostic queries now show STABLE aligned with its peers.

### Action 2 — Forward-compatibility (orchestration gap close)

gokustats-back-end PR [#5637](https://github.com/Artemis-xyz/gokustats-back-end/pull/5637) — "feat(dagster): add daily_nextgen_stable_job — fix evm_all orchestration gap" — opened 2026-05-25 14:09 UTC by Samir.

Diff is 11 lines in `artemis_dagster/jobs/nextgen_transform_jobs/chain_jobs.py`:

```python
# Stable Jobs
daily_nextgen_stable_job = define_asset_job(
    "daily_nextgen_stable_job",
    tags={"owner": "Alex Weseley"},
    selection=AssetSelection.groups("stable"),
)
daily_nextgen_stable_sensor = make_job_completion_sensor(
    job_to_watch="daily_nextgen_registry_job",
    job_to_run=daily_nextgen_stable_job,
)
```

Auto-enrolled into `daily_nextgen_evm_all_sensor`'s watch list via `evm_all_jobs._discover_evm_chain_jobs()` (introspects `vars(chain_jobs)` for sensors named `*_after_daily_nextgen_registry_job` — the new sensor matches by construction).

Owner tag mirrors the dbt-side STABLE pipeline author (`cfd4ecd4b` was `alexwes`).

## Outcomes

- Immediate: next `daily_nextgen_evm_all_job` (post-Action 1) compiles successfully; STABLE branch projects 26 cols + `_dbt_load_type` = 27 cols, matches peers.
- Forward: after gokustats #5637 merges and the Dagster code location rebuilds, STABLE's three Gold views refresh daily via the new sensor → schema rollover is automatic on the next `gold_schema()` widening.
- Pattern: documented as the cascade-refresh-stale-chain skill in this directory. Future widening should follow the SKILL.md pre-flight checklist before merge.

## Why this matters beyond STABLE

`gold_schema()` is the canonical place to add cross-chain columns. The 2026-05-25 incident showed that the cost of an orchestration gap is silent until the schema widens — and widening will widen again. Every active chain in `evm_chains_config()` needs a daily Dagster materialization path; the auto-discovery helper in `evm_all_jobs.py` exists to enforce that by construction. STABLE was the gap that proved the discipline.

The SKILL.md *Pre-flight checklist when widening `gold_schema()`* is the operational lesson — verify orchestration coverage before changing the schema, not after.
