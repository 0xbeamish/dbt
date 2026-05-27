# Metrics — CLAUDE.md

Operator guidance for `nextgen_dbt/models/metrics/`. Read alongside the parent `nextgen_dbt/CLAUDE.md` (FQN convention, per-VM schema layout, chain-scope vars) and the sibling `nextgen_dbt/models/metrics/evm/cubes/CLAUDE.md` (cube-authoring conventions, pricing-view exclusion).

**Two runbooks live here.** Pick the right one for the scope of your fix:

| Runbook | Scope | Wall clock | Cost | Use when |
|---|---|---|---|
| **Chain-wide catch-up** (Phase 1 + Phase 2 below) | All cubes, all dates, chain-wide | 2–5h | $40–$80 (~600–1200 credits) | Post-merge rebuild after a metrics-touching PR; Dagster staleness recovery; on-demand fresh surface |
| **Slim slice** (further down) | Single contract × single chain, end-to-end (dim → core/evm → cubes → QH) | 15–20 min | ~10–20 credits | Per-token investigation iteration (dim fix → re-verify in QH); single-contract upstream data correction |

The slim-slice runbook is **~10–30× cheaper and faster** than the chain-wide catch-up. Reach for it whenever the fix is scoped to one contract; reach for the chain-wide catch-up only when the fix actually changes every chain row.

---

## Always couple a Quality Hub refresh to a metrics refresh

Any ad-hoc `dbt run` that materializes a metrics model MUST also refresh `group:quality_hub` in the same invocation, or as an immediate sequential follow-up. The two runbooks below already chain a Quality Hub step; this rule states the convention as a standalone so that **any** ad-hoc intervention outside those runbooks (one-off backfills, a single-cube re-run, a per-contract poke) preserves the property.

**Canonical invocations** — pick one:

```bash
# Single invocation — dbt orders by dependency, Quality Hub runs after the cubes
dbt run --select <your_metrics_models>+ group:quality_hub --target prod

# Sequential — useful when the metrics step is long enough that you want a checkpoint
dbt run --select <your_metrics_models> --target prod \
  && dbt run --select group:quality_hub --target prod
```

**`--full-refresh` restriction.** In the routine path, if the metrics step needs `--full-refresh`, use the **sequential form only** — pass `--full-refresh` exclusively to the metrics invocation, not to `group:quality_hub`. In the single-invocation form, `--full-refresh` propagates to every model in the selection and would drop+recreate `agg_quality_hub_metric_observations`, destroying the rolling-90-day historical `run_date` comparison snapshots that downstream consumers (Slack alert trend lines, dashboard delta charts) may rely on. Quality Hub regenerates today's `run_date` snapshot on each incremental run; routine `--full-refresh` on it adds no value and erases history.

**Exception — post-major-upstream-cube-refactor.** When the metrics-cube logic shifts substantially (e.g. PR #5176's wide-cube reshape that reshapes the comparison-surface columns, or a chainless-grain cube class going from broken to live), the historical `run_date` snapshots in `agg_quality_hub_metric_observations` were computed against now-defunct cube logic — they're comparison artifacts of an old surface, not a useful trend record. In that case `--full-refresh` on QH IS the right call (fresh single-snapshot under the new schema, no misleading historical trend). Requires explicit Chris-ratify per the destructive-action protocol (not a routine operator call). When invoking, accept that the rolling-90-day comparison snapshot window is erased. The 2026-05-27 post-#5176 + post-#5226 metrics refresh exercised this exception; see dispatch chain around tg 6993-7017 for the empirical reference.

**`group:quality_hub` scope** (updated 2026-05-26 for the canonical observation refactor): the `quality_hub:` directory block sets `+group: quality_hub` for all models under `models/quality_hub/`, including `cross_source_checks/`. Covers the canonical long table (`agg_quality_hub_metric_observations`), derived pairwise/grid views (`vw_quality_hub_metric_pairwise_diffs`, `vw_quality_hub_metric_grid`), the semantic mapping dim, and the Dune supply source table (`agg_dune_stablecoin_supply`). Retired `agg_comparison_*`, `vw_comparison_*`, external-peg summary, and migration-validation compatibility assets are intentionally no longer part of the group.

**Why this rule is load-bearing.** The Quality Hub downstream-cube sensor watches per-VM job completion, not asset freshness. A `dbt run` triggered from an operator console does NOT fire the daily metrics job, so the sensor does not see the cubes as "updated" and the Quality Hub comparison surface stays pinned to the previous job's snapshot. Skipping the Quality Hub step leaves Quality Hub cubes stale — comparison Slack alerts and dashboards continue to read pre-refresh numbers, masking the very change the refresh was supposed to surface.

**Future state.** Asset-level coupling between the metrics cubes and the Quality Hub downstream cubes (tracked as a separate refactor) will let the Quality Hub refresh fire automatically on cube materialization. Until that lands, the manual chaining above is required for every ad-hoc refresh.

---

## When to run (chain-wide catch-up)

Three triggers — all share the same shape:

1. **Post-merge full-rebuild after a metrics-touching PR.** Cube logic change, dim schema change feeding cubes, pricing-view change, or any edit under `models/metrics/evm/{cubes,breakdowns}/` that doesn't naturally backfill via the standard 3-day incremental lookback.
2. **Dagster image staleness recovery.** Dagster Cloud's compiled manifest cache lags reality (typical when `compile.yml` breaks on `main`, or when sensors paused during an incident). The local catch-up bypasses Dagster + materializes from the latest `main` SHA directly.
3. **On-demand catch-up.** Operator wants a fresh ETH-stablecoin surface without waiting for the next daily cron.

For non-EVM metrics (svm / movevm / nearvm / tvm / xrpl), the same shape applies but with the per-VM group selectors + per-VM lock-switch vars. The EVM runbook below is the canonical reference.

For **per-contract iteration** (e.g. an analyst surfaces a single-token issue), skip Phase 1 + Phase 2 entirely and use the slim-slice runbook further down.

---

## Phase 1 — EVM metrics full-refresh

```bash
cd ~/dbt/nextgen_dbt
source ../syncenv

dbt run \
  --select group:metrics_evm group:metrics_shared \
  --target prod \
  --full-refresh \
  --vars '{
    # Umbrella full-refresh gate by cadence (Chris ratify tg 6277).
    # Set to true → all cubes at that cadence honor --full-refresh.
    # Set to false (or omit) → those cubes fall back to incremental even with
    # --full-refresh present. `--select` still narrows which cubes execute;
    # the umbrella controls WHETHER --full-refresh applies at that cadence.
    "allow_full_refresh_evm_daily_metrics": true
    # "allow_full_refresh_evm_weekly_metrics": true,    # uncomment when enabling weekly rollups
    # "allow_full_refresh_evm_monthly_metrics": true,   # uncomment when enabling monthly rollups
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

The 3 umbrella lock-switch vars above cover the entire EVM cube family (post Chris tg 6277 ratify). Per-cube vars retired — the umbrella gates whether `--full-refresh` is HONORED at that cadence; `--select` narrows WHICH cubes execute. Example: `dbt run --select agg_daily_evm_supply_metrics_chain_contract --full-refresh --vars '{"allow_full_refresh_evm_daily_metrics": true}'` full-refreshes only that cube. Views (5 breakdowns + the p2p view + `dim_metric_catalog` under `metrics_shared`) materialize as views and regenerate atomically with no lock-switch involvement. The legacy `parity_*` siblings were retired in the wide-cube cutover.

| Cadence | dbt group | Umbrella var | Cubes covered |
|------|-----------|-----------------|---------------|
| daily | `metrics_evm` | `allow_full_refresh_evm_daily_metrics` | 14 daily cubes (transfer / supply / fees families) |
| weekly | `metrics_evm` | `allow_full_refresh_evm_weekly_metrics` | 9 dormant weekly rollups (`enabled: false` until Phase 1.9 enable-PR) |
| monthly | `metrics_evm` | `allow_full_refresh_evm_monthly_metrics` | 9 dormant monthly rollups (`enabled: false` until Phase 1.9 enable-PR) |

**Daily cube enumeration** (14):
- Transfer family (11): `agg_daily_evm_transfer_metrics_chain_contract_transfer_type` (SSOT), `_chain_contract`, `_chain_contract_address_transfer_type`, `_chain_asset_class`, `_chain_asset_class_transfer_type`, `_symbol`, `_symbol_transfer_type`, `_chain_protocol`, `_chain_protocol_transfer_type`, `_protocol`, `_protocol_transfer_type`
- Supply family (2): `agg_daily_evm_supply_metrics_chain_contract`, `_chain_asset_class`
- Fees family (1): `agg_daily_evm_fees_metrics_chain_asset_class`

### Lock-switch naming convention

`allow_full_refresh_evm_<cadence>_metrics`, with `<cadence>` ∈ `{daily, weekly, monthly}`. The 3 umbrella vars apply uniformly across the EVM cube family at each cadence — operators no longer need to enumerate per-cube vars to scope a full-refresh; combine the umbrella with `--select <cube>` to scope which cubes participate.

Pre-Chris-tg-6277 the runbook listed 27 per-cube lock-switches; the umbrella consolidation collapses that surface area + the gokustats-back-end NextgenDbtConfig fields to a 3-field shape. The legacy `allow_full_refresh_token_transfer_metrics` var is RETAINED in dbt_project.yml (with inline comment) for 6 non-EVM cubes (xrpl, tvm, svm, stellar, nearvm, movevm) pending their per-VM rename refactor — those cubes still read the OLD per-cube var name; remove the declaration when per-VM refactor flips them.

### Maintenance: adding a new EVM cube

When a new cube lands in `models/metrics/evm/cubes/`:

1. **Author the cube** with `protect_from_full_refresh` tag + `full_refresh=var("allow_full_refresh_evm_<cadence>_metrics", false)` in its `config()` block (per `nextgen_dbt/models/metrics/evm/cubes/CLAUDE.md`). Choose `<cadence>` to match the cube's materialization cadence (daily / weekly / monthly).
2. **No new var declaration needed** — the umbrella default in `dbt_project.yml` already covers the cadence.
3. **No runbook surgery needed** — the cube auto-participates in the umbrella's gate at its cadence. Update the "Daily cube enumeration" list above when adding to the daily family for discoverability.
4. **Wire the Dagster companion** per `nextgen_dbt/CLAUDE.md` `/add-nextgen-variable` invocation (NextgenDbtConfig field + vars_dict passthrough in `gokustats-back-end/artemis_dagster/dbt_assets/snowflake_nextgen.py`).

If steps 1-2 are skipped (no protect_from_full_refresh tag, or no var lookup), the cube full-refreshes unconditionally on `--full-refresh` — fine if the table is small but dangerous on a 10B-row supply cube. Always couple the tag + var pattern for any incremental ≥1B rows.

---

## Phase 2 — quality_hub regen

After Phase 1 reports `Done. PASS=N WARN=N ERROR=0`, sequence the Quality Hub regen:

```bash
dbt run --select quality_hub --target prod
```

**`--full-refresh` on quality_hub — usually no, exception for post-major-refactor.** In the steady-state routine path, the canonical observation table reads the freshly rebuilt metrics cubes through the inline Quality Hub adapter and appends a daily `run_date` snapshot. A routine full-refresh on quality_hub doesn't add value — the Phase 1 cube refresh already replaces the underlying data the QH adapter reads — and erases the rolling-90-day historical `run_date` comparison snapshots.

**Exception — post-major-upstream-cube-refactor.** When the metrics-cube logic shifts substantially (e.g. PR #5176 wide-cube reshape, or a chainless-grain cube class going from broken to live), the historical `run_date` snapshots were computed against the OLD cube schema/logic — they're stale comparison artifacts, not useful trends. `--full-refresh` on QH in this case yields a clean fresh snapshot under the new schema. Requires explicit Chris-ratify per the destructive-action protocol. See the "Always couple a Quality Hub refresh" section above for the standalone ratify framing.

Runtime: ~5-15 minutes on `NEXTGEN_EVM_XL` (the comparison group's pinned warehouse per the project block in `dbt_project.yml`). Cost: negligible (single-digit credits).

### Why Phase 2 is sequenced AFTER Phase 1

Quality Hub's inline adapter JOINs the metrics cubes to legacy and reported source tables for parity diffs. If quality_hub runs before metrics cubes are rebuilt, the comparison surface still reflects the stale pre-rebuild state — every comparison-driven Slack alert + dashboard reads pre-rebuild numbers. Sequencing Phase 1 → Phase 2 lets the comparison surface immediately reflect the rebuild result + surface any parity drift the rebuild introduced.

If Phase 1 errors out (PASS < expected count, ERROR > 0), DO NOT fire Phase 2 — quality_hub against a half-rebuilt metrics surface produces misleading parity output. Triage Phase 1 first.

### Seed bootstrap — `quality_hub_metric_series_seed`

The `dim_quality_hub_metric_series` model reads from `{{ ref('quality_hub_metric_series_seed') }}`, which `dbt_project.yml` configures to materialize at `RAW.QUALITY_HUB.quality_hub_metric_series_seed`. **If this seed has never been loaded into prod**, the schema `RAW.QUALITY_HUB` does not exist and the dim fails with `Schema 'RAW.QUALITY_HUB' does not exist or not authorized`, cascading SKIPs to the SSOT + the two derived views (`vw_quality_hub_metric_pairwise_diffs`, `vw_quality_hub_metric_grid`).

If you hit this error on the first QH refresh after the seed was added to the repo, run the bootstrap step first:

```bash
dbt seed --select quality_hub_metric_series_seed --target prod
```

This auto-creates the `RAW.QUALITY_HUB` schema (if your role has `CREATE SCHEMA` on `RAW`) + loads the seed rows. Then re-fire the Phase 2 step normally. If `CREATE SCHEMA` fails on grants, escalate per the artemis-quality-hub master plan §11 A3 ACL grants — `dbt_project.yml` comments the `quality_hub:` directory block as "ops-side per master plan §11 A3". Do NOT add a post-hook `GRANT` in the seed config (per the same comment).

Alternatively, replacing `dbt run` with `dbt build` for Phase 2 sequences the seed automatically (because the seed carries `+group: quality_hub`):

```bash
dbt build --select group:quality_hub --target prod [--full-refresh]
```

`dbt build` also runs tests on every model after it builds, which may surface noise on a freshly-rebuilt-from-scratch surface; stick with the `dbt seed` + `dbt run` sequence if you want the cleanest separation.

Empirical reference: this bootstrap step was missed on the 2026-05-27 QH refresh dispatch; the `dbt seed` invocation worked cleanly (auto-created `RAW.QUALITY_HUB`, loaded 21 series mappings in ~5s), then the Phase 2 `--full-refresh` re-fire completed end-to-end (5 models PASS, 0 ERROR, ~6 min wall).

---

## Slim-slice runbook — single contract × single chain

Per-contract iteration loop for analyst-driven investigations. Refreshes the dim, the core/evm fact layer, the metric cubes, and the QH SSOT for one contract end-to-end. Avoids the chain-wide `--full-refresh` cost.

### When to use

Reach for slim slice when ALL of these hold:

- The fix is scoped to **one contract** (per-token investigation where the dim, the address-balance trail, the metric cubes, and the QH comparison surface all need to reflect a single contract's change).
- The fix is **recent or current-day** (the chain-grain rollup cubes catch dates within the 7-day lookback automatically; older dates require Mode C bounded backfill or `--full-refresh`).
- You want to **iterate quickly** — edit the dim seed, re-run the slice, re-verify in QH, repeat.

Reach for the chain-wide catch-up (Phase 1 + Phase 2 above) when the fix spans many contracts, or when the affected date range exceeds the 7-day lookback on chain-grain cubes.

### How it works (one paragraph)

Of the 14 daily EVM cubes under `models/metrics/evm/cubes/`, **6 are contract-grain** (`agg_daily_evm_transfer_metrics_chain_contract_transfer_type`, `agg_daily_evm_transfer_metrics_chain_contract_address_transfer_type`, `agg_daily_evm_transfer_metrics_chain_contract`, `agg_daily_evm_supply_metrics_chain_contract`, `agg_daily_evm_transfer_metrics_symbol`, `agg_daily_evm_transfer_metrics_symbol_transfer_type`) — they consume the `fully_backfill_contracts` var via `run_stablecoin_detection` into the `_sc_detected_contracts` session bridge, which widens both the source CTE OR-clause and the DELETE predicate's OR-clause via `build_stablecoin_contract_date_pred_filter`. The symbol-grain pair is chainless (chain disambiguated via `contract_address`) but still bridge-users because `contract_address` lives in the target schema. The other **8 cubes are chain-grain or entity-grain rollups** (`agg_daily_evm_transfer_metrics_chain_asset_class`, `agg_daily_evm_transfer_metrics_chain_asset_class_transfer_type`, `agg_daily_evm_supply_metrics_chain_asset_class`, `agg_daily_evm_fees_metrics_chain_asset_class`, `agg_daily_evm_transfer_metrics_chain_protocol_transfer_type`, `agg_daily_evm_transfer_metrics_chain_protocol`, `agg_daily_evm_transfer_metrics_protocol`, `agg_daily_evm_transfer_metrics_protocol_transfer_type`) — they intentionally omit the bridge because the target table has no `contract_address` column, so the bridge DELETE predicate would parse-fail. They recover via the standard 7-day incremental lookback, which re-aggregates every (chain, date) tuple in the window — any upstream contract-level change auto-propagates. The 3 new entity-family cubes (`chain_protocol`, `protocol`, `protocol_transfer_type`) follow the same bridge-omitted stance — the entity grain rolls up across contracts. The core/evm fact layer (`fact_evm_token_transfers`, `fact_evm_address_balances`) consumes `fully_backfill_contracts` directly. The QH SSOT (`agg_quality_hub_metric_observations`) has a `pre_hook` that wipes today's `run_date` snapshot on every incremental run, so re-running it regenerates today's canonical long comparison output atomically over the freshly-rebuilt cubes.

### Worked example — M/eth

```bash
cd ~/dbt/nextgen_dbt
source ../syncenv

# 1. Edit the dim seed (manual)
#    Open nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv
#    Add or fix M's row:
#      chain=ethereum, contract_address=0x866A2BF4E572CbcF37D5071A7a58503Bfb36be1b,
#      asset_class=stablecoin, protocol_code=m0, contract_type=token, ...
#    Follow the canonical retire-flag pattern per nextgen_dbt/models/dimensions/CLAUDE.md.

# 2. Rebuild the dim (seed → bronze → silver → gold)
dbt run --select +gold_protocol_contracts --target prod

# 3. Backfill the contract through the core/evm fact layer (transfers + balances)
dbt run \
  --select fact_evm_token_transfers fact_evm_address_balances \
  --target prod \
  --vars '{
    "only_run_chains": ["ethereum"],
    "fully_backfill_contracts": ["0x866A2BF4E572CbcF37D5071A7a58503Bfb36be1b"]
  }'

# 4. Refresh the metric cubes upstream of the QH comparison surface.
#    Selection rationale: 4 contract-grain bridge users (transfer_metrics_chain_contract_transfer_type,
#    supply_metrics_chain_contract, transfer_metrics_chain_contract_address_transfer_type,
#    transfer_metrics_chain_contract) cover the per-contract QH cubes; 2 chain-grain rollups
#    (transfer_metrics_chain_asset_class, supply_metrics_chain_asset_class) cover chain-aggregate
#    QH signals. The other 8 EVM cubes (transfer_metrics_symbol[_transfer_type],
#    transfer_metrics_chain_asset_class_transfer_type, fees_metrics_chain_asset_class,
#    and the 4 entity-family cubes chain_protocol[_transfer_type] + protocol[_transfer_type])
#    are not load-bearing for a per-contract slim slice — add them only if their breakdowns
#    matter to your investigation.
dbt run \
  --select agg_daily_evm_transfer_metrics_chain_contract_transfer_type agg_daily_evm_supply_metrics_chain_contract \
           agg_daily_evm_transfer_metrics_chain_contract_address_transfer_type agg_daily_evm_transfer_metrics_chain_asset_class \
           agg_daily_evm_transfer_metrics_chain_contract agg_daily_evm_supply_metrics_chain_asset_class \
  --target prod \
  --vars '{
    "only_run_chains": ["ethereum"],
    "fully_backfill_contracts": ["0x866A2BF4E572CbcF37D5071A7a58503Bfb36be1b"]
  }'

# 5. Refresh Quality Hub. Group selector covers the canonical observation table
#    (pre_hook wipes today's snapshot and re-emits over the freshly rebuilt cubes)
#    and derived pairwise/grid views. Per the rule at the top of this file, this
#    step is mandatory after any metrics refresh — the Quality Hub sensor watches
#    job completion, so an ad-hoc cube refresh never reaches it.
dbt run --select group:quality_hub --target prod

# 6. Verify in QH (the grid view auto-refreshes from canonical observations)
dbt show --inline "select block_date, contract_address, value_legacy_filtered,
                          value_nextgen_observed, worst_pairwise_status
                   from {{ ref('vw_quality_hub_metric_grid') }}
                   where contract_address = '0x866a2bf4e572cbcf37d5071a7a58503bfb36be1b'
                     and metric = 'transfer_volume'
                     and run_date = (select max(run_date)
                                     from {{ ref('agg_quality_hub_metric_observations') }})
                   order by block_date desc" \
  --target prod --limit 30
```

### Runtime + cost (per-step breakdown)

Per-step transparency; totals + the chain-wide comparison live in the decision table at the top of this file (source of truth — update there if these step estimates shift, not in two places).

| Step | Wall clock | Warehouse | Credits |
|---|---|---|---|
| 2. Dim rebuild | ~2–3 min | `NEXT_GEN_XL` | <1 |
| 3. Core/evm (transfers + balances) | ~3–5 min | `NEXTGEN_EVM_LARGE` | 2–5 |
| 4. Metric cubes (6 cubes) | ~5–8 min | `NEXTGEN_EVM_LARGE` (no `--full-refresh`, no 4XL bump) | 5–10 |
| 5. QH canonical observations + derived views | ~3–5 min | `NEXTGEN_EVM_XL` | 1–2 |

### Gotchas — read before running

1. **Chain-grain and entity-grain cubes cannot be contract-scoped.** The 8 cubes listed in "How it works" above (`agg_daily_evm_transfer_metrics_chain_asset_class`, `agg_daily_evm_transfer_metrics_chain_asset_class_transfer_type`, `agg_daily_evm_supply_metrics_chain_asset_class`, `agg_daily_evm_fees_metrics_chain_asset_class`, `agg_daily_evm_transfer_metrics_chain_protocol_transfer_type`, `agg_daily_evm_transfer_metrics_chain_protocol`, `agg_daily_evm_transfer_metrics_protocol`, `agg_daily_evm_transfer_metrics_protocol_transfer_type`) aggregate across contracts at GROUP BY time; the target table has no `contract_address` column, so the bridge DELETE predicate would parse-fail. They recover via the 7-day lookback for recent issues. For dates older than 7 days, either use `backfill_start_date` + `backfill_end_date` + `fully_backfill_chains` (Mode C, still chain-scope), or escalate to the chain-wide catch-up.

2. **`only_run_chains` is load-bearing.** Without it, every chain in `metrics_enabled_chains()` participates. Today that's `['ethereum']` only, so omitting is benign — but as the gate macro expands (see `nextgen_dbt/CLAUDE.md` "gate-macro lifecycle"), unscoped runs widen. Always pass `only_run_chains` for slim-slice iteration.

3. **Bridge OR-clause is not chain-scoped at the predicate layer** (`build_stablecoin_contract_date_pred_filter.sql:97-105`). SQL precedence parses the predicate as `((date_range AND chain_filter) OR bridge)`, so a contract in the bridge gets DELETE-and-reinserted on every chain it appears in. For single-chain tokens (M, ANGLE_USD, etc.) this is benign — the contract only exists on Ethereum, so no rows match on other chains. For multi-chain contracts (USDC, USDT, …) the DELETE widens beyond `only_run_chains`. Re-insert is safe (the CTE filter + labeled view cover all chains), but watch the DELETE row-count delta if the contract's chain footprint matters. To keep the bridge tight for a slim-slice run, add `"enable_stablecoin_detection": false` to the Step 4 `--vars` block — `run_stablecoin_detection` short-circuits and the bridge gets populated from `fully_backfill_contracts` only, so no sibling dim change can sneak into the DELETE scope:

    ```bash
    # Step 4 variant — auto-detection off, manual list is the only contributor to the bridge
    dbt run \
      --select agg_daily_evm_transfer_metrics_chain_contract_transfer_type agg_daily_evm_supply_metrics_chain_contract ... \
      --target prod \
      --vars '{
        "only_run_chains": ["ethereum"],
        "enable_stablecoin_detection": false,
        "fully_backfill_contracts": ["0x..."]
      }'
    ```

4. **Stablecoin detection is dim-driven by default.** `run_stablecoin_detection` reads `gold_protocol_contracts WHERE asset_class='stablecoin' AND is_current=TRUE` to auto-detect candidates. If the contract isn't classified as stablecoin in the dim, auto-detection won't pick it up — but the manual `fully_backfill_contracts` var forces the bridge regardless. Step 1 (dim edit) is therefore optional if you're iterating on cube logic against a known contract; mandatory if you're correcting a missing dim classification that's the actual root cause.

5. **Watermarks advance after each cube run.** `metadata_recency.synced_through_ts` updates via the post-hook on each successful cube run. The bridge re-detects only NEW dim changes since the last sync. To force another iteration on the same contract, pass `fully_backfill_contracts` again on the next run — the manual var is independent of the watermark.

6. **The QH SSOT regenerates today's snapshot only.** `agg_quality_hub_metric_observations.pre_hook` wipes only `run_date = current_date`. Historical comparison snapshots are untouched. For "right now" investigations this is the correct shape. To backfill historical comparison snapshots, fall through to the daily Dagster schedule.

7. **Pre-auth Snowflake.** The 15–20 min run can brush against the external-browser auth window during a long iteration loop. Run `snowsql -c artemis -q "SELECT 1;"` before kickoff. Safe to retry on auth expiry — CTAS staging is the first step every model does; if auth dies mid-staging, the target table is untouched.

8. **`--vars` chain/contract values MUST be JSON lists** (PR #4944). `--vars '{"only_run_chains": "ethereum"}'` (bare string) and `--vars '{"only_run_chains": ["eth"]}'` (canonical-name typo) now fail loud at `dbt compile` with a corrective hint — they no longer silently produce zero-row output. Always wrap values in JSON arrays: `["ethereum"]`, never the bare `"ethereum"`. Canonical chain names come from `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv` (the `chain` column).

### Load-bearing implementation references

If anything below is renamed or removed, the slim-slice claim has to be re-validated:

- **Cube path:** `run_stablecoin_detection.sql` (`fully_backfill_contracts` var read), `create_stablecoin_detection_bridge.sql` (bridge populated from manual + auto-detected), `build_stablecoin_contract_date_pred_filter.sql` (bridge OR-clause emit, see "BRIDGE TABLE" header). Default `enable_stablecoin_detection: true` in `nextgen_dbt/dbt_project.yml`.
- **Core/evm path:** `build_chain_contract_date_{cte,pred}_filter.sql` (direct Jinja-list path on `fact_evm_token_transfers`), `build_ab_{cte,pred}_filter.sql` + `create_backfill_targets_bridge.sql` (bridge path on `fact_evm_address_balances`).
- **Chain-grain bridge-omission rationale:** `agg_daily_evm_transfer_metrics_chain_asset_class.sql` (in-source `--- Phase 1.4 detection bridge: OMITTED at chain-grain ---` comment block — canonical explanation of why the bridge is intentionally absent at chain-grain; entity-grain cubes carry the same stance via `legacy_all_filter(use_bridge=false)`).

---

## Operational tips (chain-wide catch-up)

- **Pre-auth Snowflake** for long runs. Phase 1's 2-5h wall time can exceed the external-browser auth window — run `snowsql -c artemis -q "SELECT 1;"` immediately before kickoff to refresh the session.
- **Safe to retry on auth expiry.** dbt's CTAS staging is the first thing every cube does; if auth dies mid-staging, the target table is untouched. Re-run the same command — dbt picks up cleanly.
- **DO NOT run Phase 1 + Phase 2 in parallel.** Phase 2 depends on Phase 1's outputs. The dispatch sequence (Phase 1 → success → Phase 2) is load-bearing.
- **Per-cube row-count check post-Phase-1.** Spot-check `SELECT COUNT(*) FROM METRICS.EVM.daily_transfer_metrics_chain_contract_transfer_type` (and siblings) against the pre-rebuild table snapshot. Drift > a few % warrants Slydell + Bolton triage before downstream consumers reload.
- **Compute consumed.** Approximate Phase 1 budget: $40-$80 on 4XL for the 14-cube full-refresh, dominated by `daily_transfer_metrics_chain_contract_address_transfer_type` (10-30B rows, ~15-25 credits on 2XL → faster but more credits on 4XL) and the two supply cubes (`daily_supply_metrics_chain_contract` + `daily_supply_metrics_chain_asset_class`). Phase 2 is single-digit credits.
- **Catch-up frequency.** This procedure is for on-demand or post-incident runs. Steady-state Dagster picks up daily; if you're firing this more than ~once a week, root-cause why the daily job is missing instead.

---

## Cross-references

- Parent: `nextgen_dbt/CLAUDE.md` (FQN convention, metrics-mart cubes overview, gate-macro lifecycle, chain-scope conventions)
- Sibling: `nextgen_dbt/models/metrics/evm/cubes/CLAUDE.md` (cube-authoring + pricing-view exclusion patterns)
- Detection bridge invariants: `nextgen_dbt/models/core/evm/CLAUDE.md` "Detection Bridge Pattern" + "Parse-Time vs Execute-Time"
- Dim editing (Step 1 of slim slice): `nextgen_dbt/models/dimensions/CLAUDE.md` (SCD2 retire-flag pattern) + `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md` (`relationship_type` vocabulary)
- Project plan: `documentation/plans/2026-04-22-metrics-mart-v1.md` (DIRECT-EVERYWHERE architecture; Phase 1.1/1.2/1.3/1.10/2.2/2.3 cube definitions; cheat-filter framing)
- Add-var skill: `/add-nextgen-variable` (5-touchpoint contract for adding a new dbt var with Dagster companion)
- Warehouse pre-hook: `nextgen_dbt/macros/snowflake/hooks/dynamic_warehouse_prehook.sql` (the LARGE→4XL elevation logic)
