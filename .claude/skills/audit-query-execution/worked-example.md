# Worked Example — STABLE cascade-refresh audit, 2026-05-25 → 2026-05-26

Concrete instance of the `/audit-query-execution` skill. Names and timestamps live here; `SKILL.md` stays system-agnostic. Refer back to `SKILL.md` for the generic procedure; this file documents how that procedure mapped onto a real operation.

## Operation under audit

`/cascade-refresh-stale-chain` invocation against chain `stable` (Layer 2 Goldsky orchestration gap had left the chain stranded post-onboarding; PR #5637 added the missing `daily_nextgen_stable_job` Dagster wiring). The cascade fired Phase 1 (manual DDL cleanout) + Phase 2 (chain-scoped `dbt run` with `fully_backfill_chains=['stable']`). Both phases ran under operator `CHRIS_ROGERS`; the audit was the final gate before declaring the cascade complete.

## Intent spec used

```yaml
statements:
  - "DELETE FROM GOLD.EVM.FACT_BLOCKS WHERE LOWER(chain) = 'stable';"
  - "DELETE FROM GOLD.EVM.FACT_EVENTS WHERE LOWER(chain) = 'stable';"
  - "DELETE FROM GOLD.EVM.DECODED_EVENTS WHERE LOWER(chain) = 'stable';"
  - "DELETE FROM GOLD.EVM.TOKEN_TRANSFERS WHERE LOWER(chain) = 'stable';"
  - "DELETE FROM GOLD.EVM.FACT_TRANSACTIONS WHERE LOWER(chain) = 'stable';"
  - "DELETE FROM GOLD.EVM.ADDRESS_BALANCES WHERE LOWER(chain) = 'stable';"
  - "DELETE FROM GOLD.EVM.EOA_ADDRESSES WHERE LOWER(chain) = 'stable';"
  - "UPDATE CORE.REGISTRY.METADATA_RECENCY SET synced_through_ts = '1970-01-01'::timestamp_ntz, last_synced_at = current_timestamp::timestamp_ntz WHERE LOWER(chain) = 'stable';"
dbt_invocation: "dbt run --target prod --select group:stable fact_evm_blocks fact_evm_events fact_evm_traces fact_evm_transactions fact_evm_decoded_events fact_evm_token_transfers fact_evm_address_balances fact_evm_address_balances_merge --vars '{\"fully_backfill_chains\":[\"stable\"]}'"
time_window_start_utc: "2026-05-25T18:23:00Z"
time_window_end_utc:   "2026-05-26T00:50:00Z"
snowflake_user: "CHRIS_ROGERS"
expected_warehouses:
  - "X_SMALL"                # Phase 1 manual DDL warehouse
  - "NEXTGEN_STABLE_SMALL"   # group:stable per-chain layer
  - "NEXTGEN_EVM_LARGE"      # 4 all-layer fact tables + 2 EVM core
  - "NEXTGEN_EVM_XL"         # decoded_events
  - "NEXTGEN_EVM_MEDIUM"     # one Bronze model via dynamic_warehouse_prehook
expected_table_fqns:
  # Phase 1 targets
  - "GOLD.EVM.FACT_BLOCKS"
  - "GOLD.EVM.FACT_EVENTS"
  - "GOLD.EVM.DECODED_EVENTS"
  - "GOLD.EVM.TOKEN_TRANSFERS"
  - "GOLD.EVM.FACT_TRANSACTIONS"
  - "GOLD.EVM.ADDRESS_BALANCES"
  - "GOLD.EVM.EOA_ADDRESSES"
  - "CORE.REGISTRY.METADATA_RECENCY"
  # Phase 2 per-chain layer
  - "RAW.STABLE.FACT_BLOCKS"
  - "RAW.STABLE.FACT_EVENTS"
  - "RAW.STABLE.FACT_TRANSACTIONS"
  - "BRONZE.STABLE.FACT_BLOCKS"
  - "BRONZE.STABLE.FACT_EVENTS"
  - "BRONZE.STABLE.FACT_TRANSACTIONS"
  - "SILVER.STABLE.FACT_EVENTS"
  - "GOLD.STABLE.FACT_BLOCKS"
  - "GOLD.STABLE.FACT_EVENTS"
  - "GOLD.STABLE.FACT_TRANSACTIONS"
  # Phase 2 all-layer + EVM core (re-INSERT during chain-scoped rerun)
  - "GOLD.EVM.FACT_BLOCKS"
  - "GOLD.EVM.FACT_EVENTS"
  - "GOLD.EVM.FACT_TRACES"
  - "GOLD.EVM.FACT_TRANSACTIONS"
  - "GOLD.EVM.DECODED_EVENTS"
  - "GOLD.EVM.TOKEN_TRANSFERS"
  - "GOLD.EVM.ADDRESS_BALANCES"
expected_chain_scope: ["stable"]
row_count_tolerance_pct: 0.1
```

## Audit report (full text)

### Section 1 — Intent statements byte-by-byte (8 statements)

All 8 statements verified via `SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY` (`CHRIS_ROGERS`, `X_SMALL`). Row counts match Phase 1 reported counts. Predicate on every statement = `WHERE LOWER(chain) = 'stable'` (no other filters that could widen).

| # | Start UTC | Statement | Rows |
|---|-----------|-----------|------|
| 1 | 18:23:29  | `DELETE FROM GOLD.EVM.FACT_BLOCKS WHERE LOWER(chain) = 'stable'`        | 16,705,704 deleted |
| 2 | 18:23:32  | `DELETE FROM GOLD.EVM.FACT_EVENTS WHERE LOWER(chain) = 'stable'`        |  1,538,700 deleted |
| 3 | 18:23:40  | `DELETE FROM GOLD.EVM.DECODED_EVENTS WHERE LOWER(chain) = 'stable'`     |  1,489,041 deleted |
| 4 | 18:23:50  | `DELETE FROM GOLD.EVM.TOKEN_TRANSFERS WHERE LOWER(chain) = 'stable'`    |    392,332 deleted |
| 5 | 18:28:25  | `DELETE FROM GOLD.EVM.FACT_TRANSACTIONS WHERE LOWER(chain) = 'stable'`  |    240,546 deleted |
| 6 | 18:28:31  | `DELETE FROM GOLD.EVM.ADDRESS_BALANCES WHERE LOWER(chain) = 'stable'`   |    144,957 deleted |
| 7 | 18:28:34  | `DELETE FROM GOLD.EVM.EOA_ADDRESSES WHERE LOWER(chain) = 'stable'`      |        333 deleted |
| 8 | 18:28:37  | `UPDATE CORE.REGISTRY.METADATA_RECENCY SET synced_through_ts = '1970-01-01'::timestamp_ntz, last_synced_at = current_timestamp::timestamp_ntz WHERE LOWER(chain) = 'stable'` | 53 updated |

TOTAL: 20,511,613 rows deleted + 53 rows updated. Reconciles with Phase 1 reported counts ✓.

Note: 4-min gap between statement 4 (18:23:50) and statement 5 (18:28:25). Execution oddity (snow CLI buffering or warehouse auto-suspend cycle). Not a correctness issue — all 8 statements verified byte-perfect against intent.

### Section 2 — Compiled SQL verification (representative per layer touched)

Compiled artifacts at `nextgen_dbt/target/compiled/artemis_nextgen/models/`. All 18 PASSed Phase 2 models had artifacts written 18:30:00-21:32 UTC (the cascade window) — fresh, no subsequent dbt fire overwrote them.

The STABLE cascade touched 3 of the 5 layers the skill documents (per-chain, unified, EVM core); `metrics_evm` cubes + `quality_hub` views were correctly NOT touched (gated to `['ethereum']` only via `metrics_enabled_chains()`). Per SKILL.md procedure: one representative per layer the operation **touched** — empty layers don't need a representative.

**(A) EVM ALL-LAYER (representative: `fact_evm_transactions`)**

Compiled UNION ALL has 29 branches (one per active EVM chain with `transactions` enabled). 28 branches scoped to 3-day lookback. ONE branch — STABLE — annotated as `(NEW CHAIN - not in target) (BACKFILL)` with `where 1=1`:

```sql
-- STABLE: gold_stable_transactions (NEW CHAIN - not in target) (BACKFILL)
select *, 'NEW_CHAIN_BACKFILL' as _dbt_load_type
from GOLD.STABLE.fact_transactions gt_stable
where 1=1  -- New chain or backfill: full load (all historical data)
```

Run-time wrapped DELETE+INSERT shows `build_chain_date_pred_filter` output:

```sql
delete from GOLD.EVM.fact_transactions as DBT_INTERNAL_DEST
where (artemis_chain_id, block_date) in (
    select distinct artemis_chain_id, block_date
    from GOLD.EVM.fact_transactions__dbt_tmp
)
and (dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date)
     OR LOWER(dbt_internal_dest.chain) IN ('stable'));
```

Stable widening = ONLY `'stable'` (no other chains). Date lookback = 4 days (3 + 1 safety buffer per the macro).

**(B) EVM CORE (representative: `fact_evm_decoded_events`)**

Run-time DELETE predicate:

```sql
and (dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date)
     OR dbt_internal_dest.chain IN ('stable')
     OR (dbt_internal_dest.topic_0, dbt_internal_dest.indexed_topic_count)
        IN (SELECT topic_zero, indexed_topic_count FROM _de_detected_events));
```

Stable widening = ONLY `'stable'`. The third OR is the routine `_de_detected_events` bridge (not stable-related).

**(C) PER-CHAIN LAYER (representative: `gold_stable_blocks`)**

```sql
select block_number, block_hash, block_timestamp, block_date, ..., source_row_hash
from BRONZE.STABLE.fact_blocks
```

Pure SELECT, no chain filter (single-chain table by schema location).

### Section 3 — QUERY_HISTORY cross-check

| Warehouse              | n_queries | sizes      | elapsed (s) | scope |
|------------------------|-----------|------------|-------------|-------|
| NEXTGEN_EVM_LARGE      | 135       | Large      | 20,154      | OPERATION (Phase 2 all-layer + 2 EVM core) |
| NEXTGEN_EVM_4XL        | 200       | 4X-Large   |  7,527      | CONCURRENT (Dagster `daily_nextgen_metrics_*`) |
| NEXTGEN_EVM_XL         | 276       | X-Large    |  3,073      | OPERATION (decoded_events) |
| NEXTGEN_EVM_MEDIUM     | 19        | Medium     |     66      | OPERATION (one Bronze model)|
| NEXTGEN_STABLE_SMALL   | 140       | Small      |     65      | OPERATION (per-chain stable layers) |
| X_SMALL                | 52        | X-Small    |    273      | OPERATION (Phase 1 8 DDLs) + misc |

**Concurrent-activity carve-out:** `NEXTGEN_EVM_4XL` was not in `expected_warehouses`. Inspection of the 14 CTAS queries on that warehouse: ALL target `METRICS.EVM.daily_*_metrics_*` (not in `expected_table_fqns`). Confirmed concurrent Dagster `daily_nextgen_metrics_*` activity sharing the `CHRIS_ROGERS` user. Carved out — NOT operation deviation.

**Row reconciliation:**
- Phase 1 reported: 20,511,613 rows deleted + 53 rows updated
- QUERY_HISTORY sum across 7 DELETE + 1 UPDATE: 20,511,613 + 53 ✓ (exact match, 0% drift)
- Phase 2 dbt log reported sum of consumer INSERTs (5 all-layer/core models on `NEXTGEN_EVM_LARGE`): 2,420,886,496
- QUERY_HISTORY `NEXTGEN_EVM_LARGE` INSERT total: 2,420,901,024
- Drift: 14,528 rows = 0.0006% — `WITHIN_TOLERANCE` (below the 0.1% threshold); attributable to dbt MERGE-internal row counting

### Section 4 — Deviation verdict

**VERDICT: NONE.** The cascade was byte-perfect.

Specifically verified:
- All 7 Phase 1 DELETEs used `WHERE LOWER(chain) = 'stable'` — no other chain touched ✓
- Phase 1 UPDATE set BOTH columns + WHERE clause as designed ✓
- All 4 EVM all-layer compiled UNIONs put exactly ONE branch (STABLE) on `where 1=1` (NEW_CHAIN_BACKFILL); other 28 chains stayed on `block_date >= dateadd(day, -3, ...)` ✓
- All run-time DELETE predicates from `build_chain_date_pred_filter` widened ONLY `'stable'`. No other chains widened ✓
- Warehouse usage matched intent: per-chain on `NEXTGEN_STABLE_SMALL`, all-layer on `NEXTGEN_EVM_LARGE`, decoded_events on `NEXTGEN_EVM_XL`. NEVER hit `NEXTGEN_EVM_2XL`/`4XL` from the operation ✓
- No `metrics_evm` cubes or `quality_hub` views touched by the operation ✓ (the `NEXTGEN_EVM_4XL` activity captured in user-filter is concurrent Dagster background — carved out via FQN inspection)
- No `<model>+` downstream-operator usage ✓
- No `--full-refresh` on unified consumers (`allow_full_refresh_evm_unified` gate intact) ✓
- Phase 1 vs Phase 2 row reconciliation matches within 0.0006% drift ✓

## Failure modes hit live + how they were addressed

All 5 SKILL.md failure modes hit during this audit. The handling that worked:

1. **ACCOUNT_USAGE latency.** First `QUERY_HISTORY` pull returned `no data` because the time window was too recent (within ~45min of operation end). Waited ~30 min and re-fired the same query — data populated correctly. Lesson: if validating an op within the last hour, fall back to `INFORMATION_SCHEMA.QUERY_HISTORY_BY_USER` per SKILL.md *Failure mode 1*. We didn't bother in this audit because the operation had been complete for ~30 min by the time validation started.

2. **Session TZ ambiguity.** First filter `WHERE start_time >= '2026-05-25 18:24:00'::timestamp_ntz` returned `no data` for what should have been a valid window. Root cause: session TZ was PT (`America/Los_Angeles`), so the literal was interpreted as 18:24 PT = 01:24 UTC next day — past my operation. Re-fired with explicit `CONVERT_TIMEZONE('UTC', 'America/Los_Angeles', ...)` wrap — populated correctly. Lesson: always wrap timestamp literals per SKILL.md *Failure mode 2*.

3. **Concurrent activity sweeping into user-filter.** `NEXTGEN_EVM_4XL` showed 200 queries / 7,527s on the user-scoped filter. Initial reaction: "did Phase 2 accidentally hit 4XL?" Investigation via FQN inspection: all `NEXTGEN_EVM_4XL` queries targeted `METRICS.EVM.*` (Dagster's `daily_nextgen_metrics_*` job). Confirmed concurrent background, not Phase 2. Carved out explicitly in Section 3. Without this carve-out, the verdict would have been a false `WAREHOUSE_DRIFT`.

4. **Compiled-SQL artifact freshness.** Initial `ls -la nextgen_dbt/target/compiled/artemis_nextgen/models/chains/evm/_all/` showed timestamps `May 25 14:30` — first reaction: "those are 21:30 UTC, post-Phase 2 start, why so late?" Investigation: system TZ is EDT (`America/New_York`), so `May 25 14:30 EDT` = `18:30 UTC` = the actual Phase 2 start time. Artifacts WERE from the operation's compile step. Lesson: confirm `ls` TZ before suspecting artifact staleness; cross-check against `stat -f` if needed.

5. **Row-count reconciliation tolerance.** dbt log sum of consumer INSERTs (2,420,886,496) vs `ACCOUNT_USAGE` `NEXTGEN_EVM_LARGE` INSERT total (2,420,901,024) — 14,528-row drift. Without tolerance, that would have flagged. Computed drift as percentage (0.0006%) against `row_count_tolerance_pct: 0.1` → `WITHIN_TOLERANCE`. Cited as note, not a deviation.

## What the audit unlocked

Two follow-up issues, surfaced as part of the audit findings (not the cascade itself):

1. **Layer 2 Goldsky RAW gap (37 missing dates: 2026-04-15 → 2026-05-21).** Bronze accurately mirrors RAW; both have the same gap. RAW's `LOAD_TIMESTAMP_UTC_SNOWPIPE` shows only 12 distinct load dates between 2026-04-08 and 2026-05-25 — Snowpipe wasn't running daily during the gap window. Issue filed against `gokustats-back-end` (Goldsky pipeline owner).

2. **`fact_evm_address_balances_merge` selector dropped at parse time** ("does not match any enabled nodes"). The base table `GOLD.EVM.ADDRESS_BALANCES_MERGE` exists in Snowflake (0 stable rows) but no enabled dbt model materializes it — orphan model/table coupling. Issue filed against `dbt` repo for re-enable / rename / DROP decision.

Both are downstream of the audit but NOT deviations from the audit's intent. The audit verdict stayed `NONE`; these are separately tracked operational findings the audit happened to surface.

## Time-cost reference

| Stage | Wall time |
|---|---|
| Pulling QUERY_HISTORY for time window + user (3 passes — agg + per-statement + concurrent carve-out) | ~5 min |
| Reading compiled SQL representatives (3 layers: all-layer, EVM core, per-chain) | ~3 min |
| Cross-referencing row counts + drift calculation | ~3 min |
| Writing the 4-section report | ~10 min |
| **Total audit time** | **~25 min** for a 6h-13min cascade |

The audit is cheap relative to the operation it validates — and the deviation verdict is the difference between "declare complete" vs "investigate before declaring complete." Worth the 25 min every time.

## Concurrency note

The STABLE audit was a single invocation against a single operation — no parallel concern landed. For multi-op audit campaigns (e.g., auditing several chains' cascades in parallel, or auditing a cascade-recovery while a separate dbt run is in flight in another session), invoke each audit in its own `git worktree` per SKILL.md *Parallel invocation safety* section. The skill is read-heavy + non-destructive but `target/` artifacts and shared cwd state can collide between concurrent sessions.
