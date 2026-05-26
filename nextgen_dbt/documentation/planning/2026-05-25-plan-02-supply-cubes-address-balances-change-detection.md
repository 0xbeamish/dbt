# Plan 02 — Supply cubes: detect `fact_evm_address_balances` changes

> **Not for autonomous completion — human implementation required.**

**Status:** Specification, not yet executed.
**Parent:** #5146
**Depends on:** Plan 01 (must land first — the cubes consume the AB watermark plumbing).
**Related:** #5118 (generalize stablecoin detection for chain-grain cubes — same mechanism, adjacent dim).

---

## Executive summary

After Plan 01 lands, `fact_evm_address_balances` will write a `CURRENT_TIMESTAMP()`-driven `md_processed_at` column on every INSERT, and will watermark its own progress in `CORE.REGISTRY.METADATA_RECENCY`. The supply cubes that read from `vw_evm_address_balances_enriched` are now one hop away from being able to detect changes in AB — they don't, today.

This plan closes that hop for the two EVM supply cubes that consume AB:

| Cube | Path | Grain | Current AB-change detection |
|------|------|-------|------------------------------|
| `agg_daily_evm_supply_metrics_chain_contract` | `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_supply_metrics_chain_contract.sql` | `(artemis_chain_id, contract_address, block_date)` | NONE — only stablecoin asset_class detection. |
| `agg_daily_evm_supply_metrics_chain_asset_class` | `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_supply_metrics_chain_asset_class.sql` | `(artemis_chain_id, asset_class, block_date)` | NONE — relies on 7-day lookback. |

Both cubes need to detect: "address_balances re-materialized some (chain, contract, date) tuples since I last ran." Surgical recompute follows.

---

## How it works today

### `agg_daily_evm_supply_metrics_chain_contract` (343 lines total)

**Phase 1b detection** (lines 27–33) — one source today:
```jinja
{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='supply_metrics_chain_contract',
      bridge_table_name='_sc_detected_contracts',
      log_header='TOKEN SUPPLY'
  ) }}
{% endif %}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}
```

Bridge: `_sc_detected_contracts (contract_address VARCHAR)` — created by `create_stablecoin_detection_bridge.sql:57`; populated from `gold_protocol_contracts` SCD2 detection + manual `fully_backfill_contracts` var.

`run_stablecoin_detection` is the existing macro that wraps this — its signature is `run_stablecoin_detection(consumer_model, bridge_table_name, log_header)`. Per the macro's own docstring + the existing call shape, the bridge is always created (empty when no detections).

**Config block** (lines 45–80) — pred filter + post-hooks:

```jinja
incremental_predicates=[
    build_stablecoin_contract_date_pred_filter(lookback_days, '_sc_detected_contracts', ...)  -- lines 52-59
],
post_hook=[
    update_metadata_recency('stablecoin_contracts', 'supply_metrics_chain_contract',
                            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
                            ..., enable_var='enable_stablecoin_detection')  -- lines 63-71
]
```

**`build_stablecoin_contract_date_pred_filter` has a `target_has_chain_column` parameter** (see the macro source, lines 59–66) that gates whether chain filters apply. Chain-grain cubes pass `target_has_chain_column=false`; contract-grain cubes pass true. **Plan 02's extensions below must respect this parameter** — the new tuple subquery for chain-grain cubes drops the `contract_address` projection, matching what the parameter implies.

What this covers: any (chain, contract) pair where `asset_class` flipped to/from `stablecoin` in the dim. The bridge rebuilds the cube's full history for that contract.

What this misses: AB itself changing for an unchanged contract. Examples:
- Plan 01's Source 1 (token_transfers data change) materialized a new balance row at (ethereum, USDC, 2024-06-15). USDC's `asset_class` hasn't changed — stablecoin detection finds nothing. The cube re-runs only the last 7 days. The historical supply for 2024-06-15 stays computed from the OLD AB row.
- Plan 01's Source 2 (orphan propagation) caused AB to recompute the cumulative balance for (ethereum, USDC, all-dates-since-2024-06-15). Same outcome — the cube doesn't know.

### `agg_daily_evm_supply_metrics_chain_asset_class` (chain-grain)

No bridge — relies on 7-day lookback. Older changes require `--full-refresh` or `backfill_start_date/end_date`. This is the chain-grain limitation #5118 already tracks; AB-change detection has the same shape problem.

---

## Where this breaks

### Scenario A: post Plan 01 — orphan propagation reaches AB but not the cube

1. T+0: dim reclassifies a topic away from `token_transfer`.
2. T+1: token_transfers' orphan cleanup deletes 200k rows.
3. T+2: AB's Plan 01 detection sees `events_metadata` watermark advanced + reads upstream `fact_evm_events` for affected tuples → bridge → recomputes balances. AB is now correct.
4. T+3: supply cube runs. Its `run_stablecoin_detection` finds nothing (asset_class unchanged). The 7-day lookback covers T-7 through T+3, but the reclassified contract's affected dates may stretch 18 months back. Supply values for those historical dates remain computed from the old (now-deleted) balance rows.

### Scenario B: cube parity-test surface drifts silently

The Quality Hub `agg_comparison_chain_contract_date` LEFT-joins legacy and nextgen on `(chain, contract, date)`. If AB recomputes a balance for a historical date and the cube doesn't pick it up, parity passes (legacy unchanged) but the cube's nextgen value is stale. Drift hides behind a green status.

---

## Proposed design

### Watermark addition

For each gated supply cube, add a watermark row per chain:

| dimension_name | consumer_model | chain | synced_through_ts (initial) |
|----------------|----------------|-------|-----------------------------|
| `address_balances_data` | `supply_metrics_chain_contract` | ethereum | `1970-01-01` |
| `address_balances_data` | `supply_metrics_chain_contract` | (each enabled chain) | `1970-01-01` |
| `address_balances_data` | `supply_metrics_chain_asset_class` | ethereum | `1970-01-01` |

Same `int_metadata_recency` writer pattern as Plan 01.

### Detection (Phase 1b extension)

The simplest implementation reuses `run_upstream_change_detection` from Plan 04. If Plan 04 hasn't landed yet, implement inline — it's the same shape as Plan 01's Source 1 (a watermarked SELECT on `md_processed_at` from the upstream fact).

```jinja
{# Existing stablecoin detection (unchanged) #}
{{ run_stablecoin_detection(
    consumer_model='supply_metrics_chain_contract',
    bridge_table_name='_sc_detected_contracts',
    log_header='TOKEN SUPPLY'
) }}

{# NEW: upstream AB-change detection #}
{% set enable_ab_change_detection = var('enable_address_balances_change_detection', false) %}
{% if enable_ab_change_detection and is_incremental() and needs_model_build() %}
    {{ run_upstream_change_detection(
        consumer_model='supply_metrics_chain_contract',
        upstream_dimension='address_balances_data',
        upstream_ref=ref('fact_evm_address_balances'),
        upstream_change_column='md_processed_at',
        bridge_table='_sc_ab_changes',
        bridge_columns=['artemis_chain_id', 'contract_address', 'block_date'],
        only_run_chains=only_run_chains,
        safety_cap=100000
    ) }}
{% endif %}
```

For Plan 02 alone (before Plan 04), implement the inline equivalent — see Plan 01 §"Source 1" for the pattern. **Note:** Plan 01's `run_stablecoin_detection` macro already implements 80% of this shape (watermark lookup + ratio guard + safety cap + fetch + bridge); a forward-friendly approach is to extend `run_stablecoin_detection` to take an optional `additional_source_fn` callback that lets Plan 02 hook the AB-change-detection without writing a parallel macro. Plan 04 makes this clean; in the interim, either inline or extend `run_stablecoin_detection`.

### Bridge schema choice

Two options:

**Option A (recommended): extend `_sc_detected_contracts` to carry tuple rows.**

Today (`create_stablecoin_detection_bridge.sql:57`):
```sql
CREATE OR REPLACE TEMPORARY TABLE _sc_detected_contracts (contract_address VARCHAR)
```

Extended:
```sql
CREATE OR REPLACE TEMPORARY TABLE _sc_detected_contracts (
    contract_address VARCHAR,         -- NULL when source is AB tuples; required when source is stablecoin detection
    artemis_chain_id VARCHAR,         -- NULL when source is stablecoin detection; required when source is AB tuples
    block_date DATE                   -- NULL when source is stablecoin detection; required when source is AB tuples
)
```

The empty-path CREATE in the macro becomes a 3-column shape; the non-empty path (VALUES insertion) needs to match — both paths must consistently emit the wider schema. **Concrete edit to `create_stablecoin_detection_bridge.sql`:**

- Lines 51–58 today (non-empty path):
  ```jinja
  CREATE OR REPLACE TEMPORARY TABLE {{ table_name }} AS
  SELECT column1::VARCHAR AS contract_address FROM VALUES {{ values | join(", ") }}
  ```
- Update to:
  ```jinja
  CREATE OR REPLACE TEMPORARY TABLE {{ table_name }} AS
  SELECT column1::VARCHAR AS contract_address,
         NULL::VARCHAR AS artemis_chain_id,
         NULL::DATE AS block_date
  FROM VALUES {{ values | join(", ") }}
  ```

  Stablecoin detection rows continue to write only `contract_address`; the other two columns are NULL. AB-change detection writes via a second `INSERT INTO _sc_detected_contracts (artemis_chain_id, block_date) SELECT ...` after the bridge is created.

- Lines 59–62 (empty path): widen to the 3-column shape above.

Pred filter handles each NULL pattern: contract-only rows trigger contract-wide rebuild (existing behavior); tuple rows trigger surgical (chain, date) DELETE.

**Option B: separate `_sc_ab_changes` bridge.**

Two bridges, each filter macro reads both. Verbose but cleanly separated.

The Plan recommends **Option A** because the pred filter already has the `_sc_detected_contracts` reference plumbed in `build_stablecoin_contract_date_pred_filter.sql` — extending in place is one filter change instead of two. If Plan 05 lands first, the unified `create_session_bridge` handles either shape; the recommendation stands.

### Pred filter extension

`nextgen_dbt/macros/incremental/build_stablecoin_contract_date_pred_filter.sql` today emits (paraphrased):

```sql
(
    block_date >= dateadd(day, -{{ lookback }}, sysdate()::date)
    OR contract_address IN (SELECT contract_address FROM _sc_detected_contracts WHERE contract_address IS NOT NULL)
)
AND chain IN ('ethereum', ...)
```

Extended:

```sql
(
    block_date >= dateadd(day, -{{ lookback }}, sysdate()::date)
    OR contract_address IN (SELECT contract_address FROM _sc_detected_contracts WHERE contract_address IS NOT NULL)
    OR (artemis_chain_id, block_date) IN (
        SELECT artemis_chain_id, block_date FROM _sc_detected_contracts
        WHERE artemis_chain_id IS NOT NULL
    )
)
AND chain IN ('ethereum', ...)
```

Note: when the cube target includes `contract_address` (the chain_contract cube), use a 3-tuple subquery instead of 2-tuple:

```sql
OR (artemis_chain_id, contract_address, block_date) IN (
    SELECT artemis_chain_id, contract_address, block_date FROM _sc_detected_contracts
    WHERE artemis_chain_id IS NOT NULL AND contract_address IS NOT NULL
)
```

Take care with the outer parens — preserve the existing parenthesization that `build_stablecoin_contract_date_pred_filter.sql` already maintains (lock test: `macros/tests/test_pred_filter_parenthesization.sql`).

### Source CTE extension

The cube's source CTE reads from `vw_evm_address_balances_enriched` and applies the same OR clauses. The view passes through `artemis_chain_id`, `contract_address`, and `block_date` from AB, so the subquery join is direct.

### Post-hook addition

Append to the existing `post_hook` list:

```jinja
post_hook=[
    update_metadata_recency(
        'stablecoin_contracts', 'supply_metrics_chain_contract',
        'GOLD.PROTOCOLS_METADATA.protocol_contracts',
        processed_chains=only_run_chains,
        enable_var='enable_stablecoin_detection'
    ),
    update_metadata_recency(
        'address_balances_data', 'supply_metrics_chain_contract',
        'GOLD.EVM.ADDRESS_BALANCES',
        processed_chains=only_run_chains,
        enable_var='enable_address_balances_change_detection',
        advance_column='md_processed_at'   {# requires Plan 01 extension to update_metadata_recency #}
    )
]
```

Note: `update_metadata_recency` advances to `MAX(advance_column)` from `dimension_fqn`. Plan 01 extends the macro to accept this argument; Plan 02 uses the extension.

### Chain-grain cube (`agg_daily_evm_supply_metrics_chain_asset_class`, 237 lines)

Same watermark + detection logic, but the bridge needs to encode `(artemis_chain_id, block_date)` only — there's no `contract_address` column on the chain-grain target.

This is structurally identical to the issue #5118 calls out. Land the detection mechanism the same way, calling `build_stablecoin_contract_date_pred_filter` with `target_has_chain_column=false` and a new `tuple_grain='chain_date'` parameter (or similar) that tells the filter to project the tuple subquery to `(artemis_chain_id, block_date)` rather than the full 3-tuple. **Concrete decision the implementer must make:** either (a) add the new parameter to the filter macro and emit two different tuple subquery shapes, or (b) emit the 3-tuple subquery but pre-project the bridge query with `SELECT DISTINCT artemis_chain_id, block_date FROM _sc_detected_contracts WHERE artemis_chain_id IS NOT NULL`. Option (b) is simpler — let Snowflake's planner deduplicate. Recommended: **(b)**.

Acknowledge in the cube source comment that historical drift older than the lookback still requires a manual backfill until a chain-grain bridge mechanism is fully standardized — that's tracked by #5118.

---

## Migration plan

| Step | Action | Notes |
|------|--------|-------|
| 1 | Ensure Plan 01 has merged and `fact_evm_address_balances` writes `md_processed_at`. Plan 01 also extended `update_metadata_recency` to accept the `advance_column` arg — verify that's in main before starting. | Hard dependency — without Plan 01, this plan is non-functional. If `advance_column` isn't yet supported, the cube post-hooks can omit it (defaults to `effective_start_ts`), but the watermark will not advance correctly because AB doesn't have `effective_start_ts`. Recommend blocking on Plan 01's macro extension before proceeding. |
| 2 | Extend `int_metadata_recency` to seed `(address_balances_data, supply_metrics_chain_contract)` and `(address_balances_data, supply_metrics_chain_asset_class)` rows per chain. Initialize to the AB rollout timestamp `T0` so the first cube run sees an empty bridge. **Concrete template:** mirror the existing pattern at `int_metadata_recency.sql:101–135` (UNION ALL loop over active_chains). The current shape is `UNION ALL SELECT '<dim_name>' as dimension_name, '<consumer>' as consumer_model, c.chain, '1970-01-01'::TIMESTAMP_NTZ as synced_through_ts FROM <chains_source> c`. Copy that block twice for the two new (dimension, consumer) pairs and set `synced_through_ts` to `T0::TIMESTAMP_NTZ`. | |
| 3 | Add `enable_address_balances_change_detection` var (default `false`) to `dbt_project.yml`. Document in `nextgen_dbt/CLAUDE.md` "Incremental Variables". | Use `add-nextgen-variable` skill. |
| 4 | Decide on bridge schema (Option A recommended). If extending in place, update `create_stablecoin_detection_bridge.sql` to write the wider schema. Bridge is always created — empty when no detections. | If Plan 05 lands first, use `create_session_bridge` instead. |
| 5 | Extend `build_stablecoin_contract_date_pred_filter.sql` with the tuple subquery, parenthesized inside the outer `AND chain IN (...)`. Add a unit test for the new clause shape. | |
| 6 | Extend `agg_daily_evm_supply_metrics_chain_contract.sql` Phase 1b to call the new detection. Add the `update_metadata_recency` post-hook. | |
| 7 | Extend `agg_daily_evm_supply_metrics_chain_asset_class.sql` Phase 1b identically (chain-grain variant). | |
| 8 | Validate in dev: synthetic AB change → cube detection picks it up → bridge populates → DELETE widens correctly → post-hook advances watermark. | Use `/snowflake-query` to inspect compiled SQL. |
| 9 | Stage rollout in prod: enable the new var (`enable_address_balances_change_detection=true`) in Dagster. Watch one full cycle. | |
| 10 | Update `nextgen_dbt/models/metrics/CLAUDE.md` "Slim-slice runbook" + "Gotchas" with the new detection path. | |
| 11 | Update `nextgen_dbt/models/metrics/evm/cubes/CLAUDE.md` with the bridge-shape extension. | |

---

## Acceptance criteria

1. **Watermarks present:** `CORE.REGISTRY.METADATA_RECENCY` has `(dimension_name='address_balances_data', consumer_model='supply_metrics_chain_contract')` and `(... 'supply_metrics_chain_asset_class')` rows per chain.
2. **Detection triggers:** synthetic AB tuple change (e.g., `UPDATE fact_evm_address_balances SET md_processed_at = current_timestamp() WHERE artemis_chain_id = X AND block_date = '2024-01-01' LIMIT 10`) is detected by the next cube run.
3. **Bridge populates correctly:** with `enable_address_balances_change_detection=true` and `enable_stablecoin_detection=false` (to isolate sources), `_sc_detected_contracts` has only AB-sourced tuple rows after a run with a synthetic AB change. Verify:
   ```sql
   SELECT contract_address IS NULL AS from_ab_only,
          artemis_chain_id IS NOT NULL AS has_tuple,
          COUNT(*)
   FROM _sc_detected_contracts
   GROUP BY 1, 2;
   -- Expected: one row, from_ab_only=true, has_tuple=true.
   ```
4. **Pred filter widens:** the compiled DELETE includes the tuple subquery, parenthesized within the outer chain AND clause.
5. **Post-hook advances watermark:** after a successful cube run, `synced_through_ts` for the AB watermark advances to `MAX(md_processed_at)` from AB.
6. **Idempotency:** second consecutive run produces an empty bridge for the AB source.
7. **Parity:** `agg_comparison_chain_contract_date` parity tests against legacy pass for the affected contract after one cube run.
8. **No regression:** existing stablecoin detection still works correctly — both bridges populate, both kinds of detection trigger their respective rebuilds.

---

## Files affected

| File | Change |
|------|--------|
| `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_supply_metrics_chain_contract.sql` | Phase 1b extended (after line 33) with AB-change detection. Post-hook list extended (line 63-71). |
| `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_supply_metrics_chain_asset_class.sql` | Same shape, chain-grain variant. |
| `nextgen_dbt/macros/incremental/build_stablecoin_contract_date_pred_filter.sql` | Add tuple subquery clause. |
| `nextgen_dbt/macros/incremental/create_stablecoin_detection_bridge.sql` | Widen schema (Option A) or unchanged (Option B). |
| `nextgen_dbt/models/registries/int_metadata_recency.sql` | Seed new watermark rows. |
| `nextgen_dbt/dbt_project.yml` | Add `enable_address_balances_change_detection: false` to `vars:`. |
| `nextgen_dbt/CLAUDE.md` | Document var + detection flow. |
| `nextgen_dbt/models/metrics/CLAUDE.md` | Update slim-slice + gotchas. |
| `nextgen_dbt/models/metrics/evm/cubes/CLAUDE.md` | Document bridge-shape extension. |
| `nextgen_dbt/macros/tests/test_build_stablecoin_contract_date_pred_filter.sql` (likely new) | Lock new clause. |

---

## Open implementation choices

1. **Bridge name** — keep `_sc_detected_contracts` (Option A) or introduce `_sc_ab_changes` (Option B). Recommended A for fewer touchpoints.
2. **Chain-grain tuple grain.** Chain-asset_class cube doesn't carry `contract_address` in its target, but the detection bridge will hold contract rows from AB. Implementer chooses whether to suppress contract column at filter emit (clean) or have the cube ignore it implicitly (looser). Either works; the former is more testable.
3. **Initial watermark timestamp.** Either `T0` (AB rollout time, empty first bridge) or `'1970-01-01'` (epoch, very first run does a full sweep). Recommend `T0` to avoid a one-time huge rebuild.
4. **Cap.** Plan 01 uses 100k tuples as the safety cap. Plan 02 should use the same; if the cube's lookback is 7 days vs AB's 3, expect ~2.3x the tuple count under normal churn. Validate against prod cardinality before final cap choice.
5. **Whether to gate behind `enable_stablecoin_detection` (the existing var)** instead of a new var. Mixing two distinct dim sources behind one gate is a usability loss but reduces the var sprawl. Recommended: distinct var for clarity.

---

## Out of scope

- Detection of view-resolved dim drift (decimals / pricing / canonical changes affecting `vw_evm_address_balances_enriched` enrichment columns). Separate plan.
- The 11 transfer-metric cubes that read from `vw_evm_token_transfers_labeled` (not from AB). Their upstream is token_transfers; if they need a similar treatment, that's a separate plan adjacent to Plan 01.
- Generalizing chain-grain cubes' bridge omission (issue #5118) — orthogonal architectural decision.
- Cube `agg_comparison_chain_contract_date` (Quality Hub SSOT) — re-runs daily via `pre_hook`, naturally absorbs new AB data; no detection needed.

---

## Risks

| Risk | Mitigation |
|------|------------|
| Bridge double-fires (stablecoin detection AND AB-change detection both add the same contract) | Acceptable — deduplication happens implicitly via DISTINCT in the subquery. Compiled SQL test covers it. |
| Pred filter parenthesization regression | Add explicit unit test covering the new clause shape; lock with `macros/tests/test_pred_filter_parenthesization.sql`. |
| First cube run after enabling absorbs the entire `md_processed_at` history (huge bridge) | Initialize watermark to `T0` per Open Choice #3. |
| Cube run wall time grows when the bridge fires | The surgical DELETE+INSERT cost is proportional to the changed tuple count; in steady state the bridge is empty and there's no cost increase. Validate on first prod cycle. |
| Cube post-hook order changes affect parity | Append post-hook AFTER the existing stablecoin one — order matters; document this. |

---

## Rollback plan

Plan 02 makes two production-state changes that require explicit rollback:

| Change | Reverted by |
|--------|-------------|
| New rows in `CORE.REGISTRY.METADATA_RECENCY` for `(dimension_name='address_balances_data', consumer_model in ('supply_metrics_chain_contract','supply_metrics_chain_asset_class'))` | `DELETE FROM CORE.REGISTRY.METADATA_RECENCY WHERE dimension_name = 'address_balances_data' AND consumer_model LIKE 'supply_metrics_%';` — safe any time. Removes the watermarks; reverted dbt code stops reading them anyway. |
| Wider `_sc_detected_contracts` bridge schema (if Option A — extending in place) | Revert `create_stablecoin_detection_bridge.sql` to the 1-column shape. Bridge is session-scoped (temp table); no persistent change in Snowflake. |

**Rollback discipline for the cubes themselves:**
- Revert the cube Phase 1b additions and post-hook extension in `agg_daily_evm_supply_metrics_chain_contract.sql` and `agg_daily_evm_supply_metrics_chain_asset_class.sql`.
- Reverting does NOT require backfilling/restoring cube data — the cubes were correct before Plan 02 (modulo the gap Plan 02 closes); reverting just restores pre-Plan-02 behavior. Existing cube rows remain valid.
- The pred filter `build_stablecoin_contract_date_pred_filter` extension (tuple subquery) reverts when the bridge schema reverts.

## Production enablement ownership

The new gate var `enable_address_balances_change_detection` defaults to `false`. **Who flips it to `true`:**

| Phase | Action | Who | When |
|-------|--------|-----|------|
| Initial deploy | Cube Phase 1b code merged with var still `false` | Implementer (PR author) | After PR review + after Plan 01 enablement complete |
| Canary | `dbt run --select group:quality_hub agg_daily_evm_supply_metrics_chain_contract --target prod --vars '{"enable_address_balances_change_detection": true, "only_run_chains": ["ethereum"]}'` (always couple with `group:quality_hub` per `nextgen_dbt/models/metrics/CLAUDE.md`) | Implementer + data ops | After Plan 01 is enabled and stable for ≥3 incrementals |
| Multi-cube | Add `agg_daily_evm_supply_metrics_chain_asset_class` to the selection | Data ops | After ethereum canary stable for 3 incrementals |
| Permanent enable | Set var to `true` in Dagster config | Data ops | After full chain rollout + parity confirmed |

**Observability signals (cube-side):**
- Cube post-hook log: `update_metadata_recency` should advance `synced_through_ts` for `(address_balances_data, supply_metrics_*, <chain>)` after each successful run.
- Bridge contents pre-DELETE: log `SELECT COUNT(*) FROM _sc_detected_contracts GROUP BY contract_address IS NULL`. Stablecoin-detection rows have `contract_address IS NOT NULL`; AB-tuple rows have `contract_address IS NULL`. Both populations should be tractable.
- Quality Hub: `agg_comparison_chain_date` and `agg_comparison_chain_contract_date` should show parity post-rollout for any chain × contract pair that triggered AB-change detection.
- Cube row counts: stable or up (never down) post-rollout — surgical (chain, date) rewrites should not delete more than they re-INSERT.

## Related

- Parent: #5146
- Hard dependency: Plan 01 (issue #5148)
- Closely related: #5118 — `metrics_chain_grain` bridge omission. Same shape, same fix family.
- Architectural background: `nextgen_dbt/models/metrics/CLAUDE.md` "Slim-slice runbook" (the chain-grain gap is documented there).
- `nextgen_dbt/models/metrics/evm/cubes/CLAUDE.md` "Canonical-view exclusion → no-row behavior" — relevant for ensuring the new tuple bridge doesn't introduce row gaps under the LEFT-JOIN pricing path.
