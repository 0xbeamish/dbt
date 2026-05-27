# Path A regen sequencing — protocol_contracts before consumer cubes

**Ratified:** 2026-05-19
**Status:** Implemented (LIVE in prod)
**PR(s):** #4796 (Phase 1), #4801 (Phase 2), #4804 (Phase 3)
**Related:** [Phase 1 junction crosswalk schema](2026-05-19-phase1-junction-crosswalk-schema.md), [Phase 2 export + operator step](2026-05-19-phase2-export-and-operator-step.md), [Phase 3 Option B two-filter anti-join](2026-05-19-phase3-option-b-two-filter-antijoin.md)

## Decision

The protocol_contracts unified design rolls out via **Path A regen sequencing**:
materialize the `protocol_contracts` + crosswalk dims FIRST, then re-materialize
downstream consumer cubes in widened-lookback mode. The pre-cutover sequence in each
Phase landing:

1. **Dim regen** — `bronze / silver / gold protocol_contracts` +
   `bronze / silver / gold protocol_contracts_token_relationships` re-materialized
   against the new seed + schema. Crosswalk gold-view propagation included.
2. **Consumer regen** — 4 wide cubes (`agg_daily_evm_token_supply`,
   `agg_daily_evm_token_supply_chain`, `agg_daily_evm_token_transfer_metrics`,
   `agg_daily_evm_token_metrics_chain`) re-materialized with `lookback_days=95` to
   widen beyond the standard 3-day window.
3. **Downstream propagation** — selector pattern `<cube>+ --exclude <cube>` runs
   comparison views + QH aggs WITHOUT re-running the wide cubes themselves
   (the wide cubes carry their own warehouse + lookback contract).
4. **QH summary refresh** — `agg_quality_hub_summary` final pass.

Operator scheduling: ~15-25 min wall-time on `NEXTGEN_EVM_2XL` per phase landing.

## Rationale

**Why Path A (dim-first), not Path B (consumer-first):**

- **Consumer cubes read crosswalk membership via NOT EXISTS subquery.** If the
  crosswalk dim is stale, the consumer cube emits incorrect `_scrubbed` flag values.
  Path B (consumer-first) would produce a transient inconsistency window where the
  cube's `_scrubbed` column carries pre-rename / pre-multi-bridge semantics.
- **Implicit ordering via cron timing.** `daily_nextgen_protocol_contracts_job` cron
  `10 3 * * *`; per-VM jobs run later in the morning. Dim materialization completes
  before any consumer reads it by construction. This is implicit (cron-time-based),
  not explicit (`deps=`-based). Flag for explicit-deps promotion if a future phase
  surfaces scheduling pressure.
- **Wide cube schema-change policy.** Original 2026-05-19 rollout assumption:
  ~~wide cubes use `on_schema_change=append_new_columns`; new flag columns land via
  schema-change on the next incremental run, and the 95-day lookback backfills the QH
  window.~~ **2026-05-26 implementation update:** metrics cubes use
  `on_schema_change=fail`. New flag columns are schema contract changes, not silent
  incremental additions. Cutovers must pair the code change with a full refresh or
  bounded historical restatement so the QH comparison window is populated deliberately.

**Why `lookback_days=95`, not `lookback_days=90` or `--full-refresh`:**

- 90 + 5-day safety margin covers the QH 90-day window edge.
- `--full-refresh` would multiply credits and lock the wide cubes for hours. The
  incremental + widened-lookback path completes in 15-25 min at 2XL.
- The 5-day overlap is well within delete+insert idempotency tolerance; redundant rows
  in the staging table get DELETE'd before INSERT.

**Why the `+ --exclude` selector pattern for downstream:**

- The 4 wide cubes carry per-model warehouse pins (`snowflake_warehouse='NEXTGEN_EVM_LARGE'`
  default, `NEXTGEN_EVM_2XL` for backfill via `override_warehouse`).
- Their downstreams (comparison views + QH aggs) carry their own warehouse pins —
  re-running them in a fresh selector subtree picks up correct warehouse routing
  without re-running the wide cubes.
- `+ --exclude` runs the downstream subgraph WITHOUT re-running the source nodes,
  avoiding the cost of materializing the wide cubes twice in a single rollout.

## Alternatives considered

- **Path B (consumer-first regen).** Rejected — produces transient inconsistency
  where consumer cubes carry stale `_scrubbed` semantics during the dim regen window.
- **Path C (no widened lookback; let normal 3-day lookback backfill the window
  organically over 90 days).** Rejected — would render the QH frontend ~92% NULL for
  ~90 days. Operationally unacceptable.
- **Path D (`--full-refresh` on all 4 wide cubes).** Rejected — multiplies credits,
  locks wide cubes for hours, blocks per-VM job scheduling. Widened-lookback
  incremental captures the same end-state.
- **Explicit Dagster `deps=` between protocol_contracts and consumer jobs.** Not
  required at v1 — implicit cron ordering works. Promotion to explicit deps deferred
  until a phase surfaces scheduling pressure (e.g., if `daily_nextgen_protocol_contracts_job`
  runtime grows past the morning per-VM start window).

## Implementation

Each Phase landing followed the same shape:

```bash
cd ~/dbt/nextgen_dbt
source ../syncenv

# Step 1 — widen lookback on the 4 wide cubes
dbt run \
  --select agg_daily_evm_token_supply \
           agg_daily_evm_token_supply_chain \
           agg_daily_evm_token_transfer_metrics \
           agg_daily_evm_token_metrics_chain \
  --target prod \
  --vars '{"override_warehouse": "NEXTGEN_EVM_2XL", "lookback_days": 95}'

# Step 2 — downstream propagation (comparison views + QH aggs)
dbt run \
  --select agg_daily_evm_token_supply+ \
           agg_daily_evm_token_supply_chain+ \
           agg_daily_evm_token_transfer_metrics+ \
           agg_daily_evm_token_metrics_chain+ \
  --exclude agg_daily_evm_token_supply \
            agg_daily_evm_token_supply_chain \
            agg_daily_evm_token_transfer_metrics \
            agg_daily_evm_token_metrics_chain \
  --target prod \
  --vars '{"override_warehouse": "NEXTGEN_EVM_2XL", "lookback_days": 95}'

# Step 3 — quality_hub_summary refresh
dbt run --select agg_quality_hub_summary --target prod \
  --vars '{"override_warehouse": "NEXTGEN_EVM_2XL"}'
```

**Post-backfill verification query:**

```sql
SELECT
  COUNT(*) AS total_rows,
  COUNT(nextgen_scrubbed_value) AS scrubbed_populated,
  ROUND(100.0 * COUNT(nextgen_scrubbed_value) / COUNT(*), 1) AS pct_scrubbed,
  MIN(block_date), MAX(block_date)
FROM CORE.QUALITY_HUB.AGG_COMPARISON_CHAIN_CONTRACT_DATE
WHERE metric ILIKE '%supply%'
  AND block_date >= dateadd('day', -90, current_date);
-- Pass criterion: pct_scrubbed > 95%
```

## Notes / Caveats

- **Path A is reusable for every protocol_contracts schema-changing PR.** Future
  Phase 4 multi-bridge backfill iterations + Phase 5 column retirement should follow
  the same sequence.
- **Long-running prod runs caveat.** Snowflake external browser auth sessions can
  timeout during multi-hour runs. For backfills expected to take >1 hour: re-authenticate
  immediately before starting (`snow sql -c artemis -q "SELECT 1;"`); consider splitting
  into smaller batches via `only_run_chains`. The current 15-25 min wall-time is safely
  under the auth-timeout window.
- **Auth-failure recovery is safe.** Failed runs leave target tables and watermarks
  untouched; the `delete+insert` materialization strategy is idempotent on retry.
