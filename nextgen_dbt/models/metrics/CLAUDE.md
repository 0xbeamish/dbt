# Metrics — CLAUDE.md

Operator guidance for `nextgen_dbt/models/metrics/`. Read alongside the parent `nextgen_dbt/CLAUDE.md` (FQN convention, per-VM schema layout, chain-scope vars) and the sibling `nextgen_dbt/models/metrics/evm/cubes/CLAUDE.md` (cube-authoring conventions, pricing-view exclusion).

The dispatch this file codifies: **local catch-up runbook for the EVM metrics surface.** When Dagster's image is stale (compile.yml regression, sensor pause, missed cron cycle), or when a metrics-touching PR merges and operators want to force-rebuild without waiting for the next scheduled tick, the procedure below produces a clean, full-refresh EVM metrics surface on demand.

---

## When to run

Three triggers — all share the same shape:

1. **Post-merge full-rebuild after a metrics-touching PR.** Cube logic change, dim schema change feeding cubes, pricing-view change, or any edit under `models/metrics/evm/{cubes,parity,breakdowns}/` that doesn't naturally backfill via the standard 3-day incremental lookback.
2. **Dagster image staleness recovery.** Dagster Cloud's compiled manifest cache lags reality (typical when `compile.yml` breaks on `main`, or when sensors paused during an incident). The local catch-up bypasses Dagster + materializes from the latest `main` SHA directly.
3. **On-demand catch-up.** Operator wants a fresh ETH-stablecoin surface without waiting for the next daily cron.

For non-EVM metrics (svm / movevm / nearvm / tvm / xrpl), the same shape applies but with the per-VM group selectors + per-VM lock-switch vars. The EVM runbook below is the canonical reference.

---

## Phase 1 — EVM metrics full-refresh

```bash
cd ~/farm-artemis-data/peter/projects/dbt/nextgen_dbt
source ../syncenv

dbt run \
  --select group:metrics_evm group:metrics_evm_parity group:metrics_shared \
  --target prod \
  --full-refresh \
  --vars '{
    # Flip ALL per-cube lock switches in the EVM family to true.
    # Each entry below corresponds 1:1 to a `full_refresh=var("allow_full_refresh_<x>", false)`
    # config in the cube SQL. Cubes lacking a lock switch (e.g. _parity siblings without a
    # dedicated var) fall through to dbt-native --full-refresh behavior; gated cubes use
    # the per-cube switch to participate. See "Cube list" below for the full mapping.
    "allow_full_refresh_token_transfer_metrics": true,
    "allow_full_refresh_token_address_metrics": true,
    "allow_full_refresh_token_metrics_chain": true,
    "allow_full_refresh_token_metrics_chain_token": true,
    "allow_full_refresh_token_metrics_chain_transfer_type": true,
    "allow_full_refresh_token_metrics_symbol": true,
    "allow_full_refresh_token_metrics_symbol_transfer_type": true,
    "allow_full_refresh_token_metrics_by_entity": true,
    "allow_full_refresh_token_supply": true,
    "allow_full_refresh_token_supply_chain": true,
    "allow_full_refresh_token_fees": true,
    "allow_full_refresh_token_transfer_metrics_parity": true,
    "allow_full_refresh_token_address_metrics_parity": true,
    "allow_full_refresh_token_metrics_chain_token_parity": true,
    "allow_full_refresh_token_metrics_chain_parity": true,
    "allow_full_refresh_token_supply_parity": true
  }'
```

### Why ETH-only is automatic

The macro `metrics_enabled_chains()` (in `nextgen_dbt/macros/config/evm_chains_config.sql`) currently returns `['ethereum']`. Cubes consume this default via the boilerplate at the top of each cube file:

```jinja
{%- set only_run_chains = var('only_run_chains', []) -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}
```

A bare `dbt run` (no `--vars '{"only_run_chains": [...]}'`) inherits the macro default — Ethereum-only output. **Do not pass `only_run_chains: ['ethereum']` explicitly** in the catch-up vars dict; it's redundant with the macro and slightly noisier in logs. As `metrics_enabled_chains()` expands (Phase B per the gate-macro lifecycle in `nextgen_dbt/CLAUDE.md`), the catch-up automatically scopes to the new set.

### Why stablecoin filtering is automatic

Every production + parity cube applies a `WHERE token_asset_class = 'stablecoin'` cheat filter inline in its SQL (per `documentation/plans/2026-04-22-metrics-mart-v1.md` Phase 1 framing). The catch-up does not need to inject the filter via `--vars` — it's baked into the cube source. Phase 3+ work that drops the cheat filter will re-shape this runbook; the lock-switch list will still be the operative surface.

### Why no warehouse override is needed

Each cube's `config()` block carries a pre-hook:

```jinja
pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')]
```

`dynamic_warehouse_prehook` inspects `flags.FULL_REFRESH` at run time. On `--full-refresh`, the per-statement warehouse is auto-elevated to `NEXTGEN_EVM_4XL` (the upper tier); on a normal incremental, it stays on `NEXTGEN_EVM_LARGE`. The catch-up gets 4XL compute automatically without an explicit `override_warehouse` var. Don't pass one unless intentionally over-provisioning (e.g., a particularly large historical backfill where 4XL is the bottleneck).

### Cube list

The 16 lock-switch vars above cover the daily EVM cube family. Weekly + monthly cubes (12 total) ship `enabled: false` at the dbt-project level and are auto-skipped by `dbt run`. Views (5 breakdowns + the p2p view + `dim_metric_catalog` under `metrics_shared`) materialize as views and regenerate atomically with no lock-switch involvement.

| Cube | dbt group | Lock-switch var |
|------|-----------|-----------------|
| `agg_daily_evm_token_transfer_metrics` | `metrics_evm` | `allow_full_refresh_token_transfer_metrics` |
| `agg_daily_evm_token_address_metrics` | `metrics_evm` | `allow_full_refresh_token_address_metrics` |
| `agg_daily_evm_token_metrics_chain` | `metrics_evm` | `allow_full_refresh_token_metrics_chain` |
| `agg_daily_evm_token_metrics_chain_token` | `metrics_evm` | `allow_full_refresh_token_metrics_chain_token` |
| `agg_daily_evm_token_metrics_chain_transfer_type` | `metrics_evm` | `allow_full_refresh_token_metrics_chain_transfer_type` |
| `agg_daily_evm_token_metrics_symbol` | `metrics_evm` | `allow_full_refresh_token_metrics_symbol` |
| `agg_daily_evm_token_metrics_symbol_transfer_type` | `metrics_evm` | `allow_full_refresh_token_metrics_symbol_transfer_type` |
| `agg_daily_evm_token_metrics_by_entity` | `metrics_evm` | `allow_full_refresh_token_metrics_by_entity` |
| `agg_daily_evm_token_supply` | `metrics_evm` | `allow_full_refresh_token_supply` |
| `agg_daily_evm_token_supply_chain` | `metrics_evm` | `allow_full_refresh_token_supply_chain` |
| `agg_daily_evm_token_fees` | `metrics_evm` | `allow_full_refresh_token_fees` |
| `parity_agg_daily_evm_token_transfer_metrics` | `metrics_evm_parity` | `allow_full_refresh_token_transfer_metrics_parity` |
| `parity_agg_daily_evm_token_address_metrics` | `metrics_evm_parity` | `allow_full_refresh_token_address_metrics_parity` |
| `parity_agg_daily_evm_token_metrics_chain` | `metrics_evm_parity` | `allow_full_refresh_token_metrics_chain_parity` |
| `parity_agg_daily_evm_token_metrics_chain_token` | `metrics_evm_parity` | `allow_full_refresh_token_metrics_chain_token_parity` |
| `parity_agg_daily_evm_token_supply` | `metrics_evm_parity` | `allow_full_refresh_token_supply_parity` |

### Lock-switch naming convention

`allow_full_refresh_<cube_short_name>`, where `<cube_short_name>` is the cube's `alias=` value with the `daily_` prefix stripped. So `agg_daily_evm_token_supply` (alias `daily_token_supply`) → `allow_full_refresh_token_supply`. Parity siblings append `_parity` (e.g. `allow_full_refresh_token_supply_parity`). This is the load-bearing convention — keep it consistent so the catch-up vars dict scales mechanically.

The dbt-side var name DOES NOT carry the `_evm_` infix (predates the metrics-database graduation). Don't rename to `allow_full_refresh_evm_token_*` — every cube SQL + every Dagster config field + this runbook would have to be swept simultaneously. The bare `token_*` form is the convention.

### Maintenance: adding a new EVM cube

When a new cube lands in `models/metrics/evm/cubes/` or `models/metrics/evm/parity/`:

1. **Author the cube** with `protect_from_full_refresh` tag + `full_refresh=var("allow_full_refresh_<short_name>", false)` in its `config()` block (per `nextgen_dbt/models/metrics/evm/cubes/CLAUDE.md`).
2. **Add the default** to `nextgen_dbt/dbt_project.yml` under `vars:` — `allow_full_refresh_<short_name>: false`.
3. **Append the lock-switch to this runbook's vars dict** (above) and to the cube table in this file.
4. **Wire the Dagster companion** per `nextgen_dbt/CLAUDE.md` `/add-nextgen-variable` invocation (NextgenDbtConfig field + vars_dict passthrough in `gokustats-back-end/artemis_dagster/dbt_assets/snowflake_nextgen.py`).

If steps 1-2 are skipped (no protect_from_full_refresh tag, or no var lookup), the cube full-refreshes unconditionally on `--full-refresh` — fine if the table is small but dangerous on a 10B-row supply cube. Always couple the tag + var pattern for any incremental ≥1B rows.

---

## Phase 2 — quality_hub regen

After Phase 1 reports `Done. PASS=N WARN=N ERROR=0`, sequence the Quality Hub regen:

```bash
dbt run --select quality_hub --target prod
```

**NO `--full-refresh` on quality_hub.** The comparison views (`vw_comparison_*`, `agg_comparison_*`) and migration-validation surface (`vw_migration_validation_*`) rely on the freshly-rebuilt metrics cubes as their LEFT-side input — they're incremental views (some materialize as tables on `delete+insert` for the comparison surface). A full-refresh on quality_hub doesn't add value here; the metrics-cube full-refresh in Phase 1 already replaces the underlying data.

Runtime: ~5-15 minutes on `NEXTGEN_EVM_XL` (the comparison group's pinned warehouse per the project block in `dbt_project.yml`). Cost: negligible (single-digit credits).

### Why Phase 2 is sequenced AFTER Phase 1

Quality Hub's comparison views JOIN the metrics cubes to legacy fact tables for parity diffs. If quality_hub runs before metrics cubes are rebuilt, the comparison surface still reflects the stale pre-rebuild state — every comparison-driven Slack alert + dashboard reads pre-rebuild numbers. Sequencing Phase 1 → Phase 2 lets the comparison surface immediately reflect the rebuild result + surface any parity drift the rebuild introduced.

If Phase 1 errors out (PASS < expected count, ERROR > 0), DO NOT fire Phase 2 — quality_hub against a half-rebuilt metrics surface produces misleading parity output. Triage Phase 1 first.

---

## Operational tips

- **Pre-auth Snowflake** for long runs. Phase 1's 2-5h wall time can exceed the external-browser auth window — run `snowsql -c artemis -q "SELECT 1;"` immediately before kickoff to refresh the session.
- **Safe to retry on auth expiry.** dbt's CTAS staging is the first thing every cube does; if auth dies mid-staging, the target table is untouched. Re-run the same command — dbt picks up cleanly.
- **DO NOT run Phase 1 + Phase 2 in parallel.** Phase 2 depends on Phase 1's outputs. The dispatch sequence (Phase 1 → success → Phase 2) is load-bearing.
- **Per-cube row-count check post-Phase-1.** Spot-check `SELECT COUNT(*) FROM METRICS.EVM.daily_token_transfer_metrics` (and siblings) against the pre-rebuild table snapshot. Drift > a few % warrants Slydell + Bolton triage before downstream consumers reload.
- **Compute consumed.** Approximate Phase 1 budget: $40-$80 on 4XL for the 16-cube full-refresh, dominated by `token_address_metrics` (10-30B rows, ~15-25 credits on 2XL → faster but more credits on 4XL) and the two supply cubes (`token_supply` + `token_supply_chain`). Phase 2 is single-digit credits.
- **Catch-up frequency.** This procedure is for on-demand or post-incident runs. Steady-state Dagster picks up daily; if you're firing this more than ~once a week, root-cause why the daily job is missing instead.

---

## Cross-references

- Parent: `nextgen_dbt/CLAUDE.md` (FQN convention, metrics-mart cubes overview, gate-macro lifecycle, chain-scope conventions)
- Sibling: `nextgen_dbt/models/metrics/evm/cubes/CLAUDE.md` (cube-authoring + pricing-view exclusion patterns)
- Project plan: `documentation/plans/2026-04-22-metrics-mart-v1.md` (DIRECT-EVERYWHERE architecture; Phase 1.1/1.2/1.3/1.10/2.2/2.3 cube definitions; cheat-filter framing)
- Add-var skill: `/add-nextgen-variable` (5-touchpoint contract for adding a new dbt var with Dagster companion)
- Warehouse pre-hook: `nextgen_dbt/macros/snowflake/hooks/dynamic_warehouse_prehook.sql` (the LARGE→4XL elevation logic)
