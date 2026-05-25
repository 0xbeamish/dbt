---
title: Post-#5066 QH rework — metrics-layer → comparison-view → frontend gap report
description: Deep trace of the metrics layer ↔ Quality Hub ↔ artemis-quality-hub frontend after the naming-refactor (#5066) + supply component-enumeration (#4988) + COALESCE peg_currency guard (#5015) + vm_type/source_system hardcode (#5119/#5120) shipped. Surfaces gaps + proposes ordered work plan.
audience: Chris (ratify rework scope) + Erlich (cross-fleet handoff items)
last_updated: 2026-05-24
---

# Post-#5066 QH rework — gap report + work plan

## Scope + framing

The metrics layer has substantially shifted across four landed-on-main PR clusters:

- **#5066** — locked naming convention + 14 cube renames + 3 new entity-family cubes (Phase 3: chain_protocol / protocol / protocol_transfer_type) + `token_asset_class` dropped from token-grain cubes (kept on chain-grain)
- **#4988 (Workstream B)** — supply cubes replaced `_raw` / `_scrubbed` / `_dust_filtered` flavor with explicit component-enumeration (`total_*` + 5 component columns: `bridged_` / `treasury_` / `premint_` / `peg_stability_` / `wrap_mint_`). Circulating supply is now a DERIVED value at the comparison-view layer (`total - sum(components)`), not a baked column on the cube
- **#5015** — COALESCE peg_currency guard on supply view surface
- **#5119 / #5120** — `vm_type` + `source_system` hardcodes on EVM transactions gold schema

The transfer-side cubes retain the `_raw` + `_scrubbed` flavor pair per Chris rule (d). The supply-side flavor design is the larger shift — and the one most likely to surface frontend integration gaps.

This report traces:
1. Each new cube alias → all downstream comparison view consumers
2. The SSOT cube (`agg_comparison_chain_contract_date`) — pivot membership + whitelist state
3. The circulating supply derivation — verifying it's correct in dbt + flagging the FE-side risk
4. The artemis-quality-hub frontend repo (cross-fleet handoff — repo not local)

---

## §1 — Metrics layer ↔ QH comparison view alignment

### §1.1 — Current cube state (14 daily + 3 new entity-family)

| Cube alias | Type | Grain | Flavor shape |
|---|---|---|---|
| `daily_transfer_metrics_chain_contract_transfer_type` | transfer | (chain, contract, transfer_type) | `_raw` + `_scrubbed` pair |
| `daily_transfer_metrics_chain_contract` | transfer | (chain, contract) | `_raw` + `_scrubbed` pair |
| `daily_transfer_metrics_chain_contract_address_transfer_type` | transfer | (chain, contract, from_address, transfer_type) | `_raw` + `_scrubbed` pair |
| `daily_transfer_metrics_chain_asset_class` | transfer | (chain, asset_class) | `_raw` + `_scrubbed` pair |
| `daily_transfer_metrics_chain_asset_class_transfer_type` | transfer | (chain, asset_class, transfer_type) | `_raw` + `_scrubbed` pair |
| `daily_transfer_metrics_symbol` | transfer | (symbol, contract) chainless | `_raw` + `_scrubbed` pair |
| `daily_transfer_metrics_symbol_transfer_type` | transfer | (symbol, contract, transfer_type) chainless | `_raw` + `_scrubbed` pair |
| `daily_transfer_metrics_chain_protocol_transfer_type` | transfer | (chain, protocol, transfer_type) | `_raw` + `_scrubbed` pair |
| `daily_transfer_metrics_chain_protocol` (NEW Row #12) | transfer | (chain, protocol) | `_raw` + `_scrubbed` pair |
| `daily_transfer_metrics_protocol` (NEW Row #13) | transfer | (protocol) chainless | `_raw` + `_scrubbed` pair |
| `daily_transfer_metrics_protocol_transfer_type` (NEW Row #14) | transfer | (protocol, transfer_type) chainless | `_raw` + `_scrubbed` pair, nextgen-only |
| `daily_supply_metrics_chain_contract` | supply | (chain, contract) | **component-enumeration** (total + 5 components) × {usd, native, holders} |
| `daily_supply_metrics_chain_asset_class` | supply | (chain, asset_class) | **component-enumeration** (total + 5 components) × {usd, holders} — no native (multi-token mix) |
| `daily_fees_metrics_chain_asset_class` | fees | (chain, asset_class) | single-family — no `_raw` / `_scrubbed` (Bolton I6: fees is single-family) |

### §1.2 — Comparison view → cube ref map

All `agg_daily_evm_token_*` refs were swept in PRs #5066 + downstream Phase 1/2/3 commits + #5104. Verified clean: zero remaining old-alias `ref()` calls in `models/quality_hub/`.

Per-cube downstream comparison views (confirmed via grep):

| Cube | Comparison view consumers |
|---|---|
| `daily_transfer_metrics_chain_contract_transfer_type` | `vw_comparison_stablecoin_transfer_volume_all`, `vw_comparison_stablecoin_transfer_count`, `vw_migration_validation_coverage_shape`, 3 EVM breakdown views, 2 metrics tests |
| `daily_transfer_metrics_chain_contract` | `vw_comparison_stablecoin_transfer_{volume,count,dau}_chain_token` |
| `daily_transfer_metrics_chain_contract_address_transfer_type` | `vw_comparison_stablecoin_dau`, `vw_comparison_stablecoin_dau_by_entity` |
| `daily_transfer_metrics_chain_asset_class` | `agg_comparison_chain_date` SSOT (dau_nextgen, dau_nextgen_all) |
| `daily_transfer_metrics_chain_asset_class_transfer_type` | `vw_comparison_stablecoin_*_chain_transfer_type` (3 views) |
| `daily_transfer_metrics_symbol` | `vw_comparison_stablecoin_*_symbol` (3 views) |
| `daily_transfer_metrics_chain_protocol_transfer_type` | `vw_comparison_stablecoin_*_by_entity` (3 views) |
| `daily_transfer_metrics_chain_protocol` (NEW) | `vw_comparison_stablecoin_*_chain_protocol` (3 NEW views) |
| `daily_transfer_metrics_protocol` (NEW) | `vw_comparison_stablecoin_*_protocol` (3 NEW views) |
| `daily_transfer_metrics_protocol_transfer_type` (NEW) | `vw_comparison_stablecoin_*_protocol_transfer_type` (3 NEW views; nextgen-only) |
| `daily_supply_metrics_chain_contract` | `vw_comparison_stablecoin_supply`, `vw_comparison_stablecoin_tokenholder_count` |
| `daily_supply_metrics_chain_asset_class` | `agg_comparison_chain_date` SSOT (holders_nextgen, holders_nextgen_all) |
| `daily_fees_metrics_chain_asset_class` | `vw_comparison_stablecoin_fees` (added post-#5066, standalone — fees-grain doesn't fit SSOT key) |

**Verdict — alignment status:** ✅ All cubes have at least one consumer; all `ref()` targets resolve clean (dbt parse verified).

### §1.3 — SSOT cube (`agg_comparison_chain_contract_date`) pivot membership

The SSOT cube pivots views whose grain matches `(block_date, chain, contract_address, metric)`. Per Chris ratify tg 6036 + the Option C precedent (#4991, #4990, issue #5012), views whose natural grain doesn't fit this shape stay STANDALONE.

**Pivoted into SSOT:**
- `vw_comparison_stablecoin_transfer_volume_all`
- `vw_comparison_stablecoin_transfer_count`
- `vw_comparison_stablecoin_supply`
- `vw_comparison_stablecoin_dau`
- `vw_comparison_stablecoin_tokenholder_count`
- `vw_comparison_stablecoin_*_chain_token` (3 views — Phase 1 of 4-PR flavor-pair initiative)
- `vw_comparison_stablecoin_*_symbol` (3 views — Phase 2)

**STANDALONE (intentionally NOT in SSOT):**
- `vw_comparison_stablecoin_*_chain_transfer_type` (3 views — Phase 4: `labeled_transfer_type` doesn't fit SSOT key)
- `vw_comparison_stablecoin_*_by_entity` (3 views — Phase 3 by_entity: `artemis_protocol_id` doesn't fit chain×contract key)
- `vw_comparison_stablecoin_fees` (1 view — gas fees are tx-level, no `contract_address`)
- `vw_comparison_stablecoin_*_chain_protocol` (3 NEW views — same artemis_protocol_id issue as by_entity)
- `vw_comparison_stablecoin_*_protocol` (3 NEW views — chainless, no chain in key)
- `vw_comparison_stablecoin_*_protocol_transfer_type` (3 NEW views — chainless + non-SSOT grain)

**Verdict — pivot membership:** ✅ Standalone classification is consistent with the SSOT key contract. Frontend / downstream consumers reading STANDALONE views must read them directly, not from the SSOT.

### §1.4 — Stale entries surfaced

Two minor stale items in the SSOT-side code (NOT blocking compile / run; cleanup candidates):

| File:line | Issue | Severity |
|---|---|---|
| `agg_comparison_chain_contract_date.sql:248` | `'stablecoin_transfer_volume_p2p'` in headline `status_overall` CASE list — `_p2p` is sunset (PR #5104 removed the comparison view) | low — dead code, no rows match the metric name anymore |
| `_comparison.yml:962` | `stablecoin_transfer_volume_p2p` in `accepted_values` whitelist for the `metric` column on the SSOT cube — same sunset issue | low — same dead-code character |

---

## §2 — Supply circulating semantic — verified in dbt

### §2.1 — Cube-side state

Confirmed via direct read of `agg_daily_evm_supply_metrics_chain_contract.sql:285-343`:

- Cube outputs: `total_supply_usd`, `total_supply_native`, `total_holders`, plus 5 component triples (`{bridged, treasury, premint, peg_stability, wrap_mint}_{supply_usd, supply_native, holders}`) = 18 numeric metric columns
- NO `_scrubbed` / `_raw` columns — fully replaced by component-enumeration
- NO `_dust_filtered` column — dropped per #4988 (dust threshold was an arbitrary legacy-imitation)

### §2.2 — Comparison view derivation

Confirmed via direct read of `vw_comparison_stablecoin_supply.sql` + `vw_comparison_stablecoin_tokenholder_count.sql`:

```jinja
-- nextgen_raw arm (line 66-75): reads total_supply_usd directly — full universe
total_supply_usd::float as value
from {{ ref('agg_daily_evm_supply_metrics_chain_contract') }}

-- nextgen_scrubbed arm (line 85-94): derives circulating via macro
{{ circulating_residual('supply_usd') }}::float as value
```

The `circulating_residual` macro (`macros/comparison/circulating_residual.sql:33-40`) emits:

```sql
(
    total_<suffix>
    - coalesce(bridged_<suffix>, 0)
    - coalesce(treasury_<suffix>, 0)
    - coalesce(premint_<suffix>, 0)
    - coalesce(peg_stability_<suffix>, 0)
    - coalesce(wrap_mint_<suffix>, 0)
)
```

5 components match the 5 cube columns. Macro is the single source of truth and is invoked uniformly across `supply_usd`, `supply_native`, and `holders` suffixes in the comparison view + the chain-grain agg_comparison_chain_date pivot.

### §2.3 — Legacy arm — comparing circulating against circulating

Confirmed `vw_comparison_stablecoin_supply.sql:55-60`:

```sql
sum(stablecoin_supply)::float as value
from {{ source('LEGACY_PROD', 'agg_daily_stablecoin_breakdown_with_labels_silver') }}
```

The legacy `stablecoin_supply` column ALREADY excludes reserve addresses by legacy methodology (via the `stablecoin_metrics_automatic_labels` macro zeroing — see `legacy_methodology/overview.md`). So the legacy arm value IS already a circulating-style number, comparable to `nextgen_scrubbed_value` (derived circulating). The `nextgen_raw_value` (full-universe total) is the diagnostic third arm.

**Verdict — circulating semantic:** ✅ dbt-side derivation + comparison arm alignment is correct. The nextgen_scrubbed_value flowing into `agg_comparison_chain_contract_date` IS the circulating supply — no FE-side derivation needed if FE reads from the SSOT cube.

---

## §3 — Frontend (artemis-quality-hub) — cross-fleet handoff

> **Companion routing doc:** the actionable cross-fleet handoff for keeping the current FE display functioning post-#5066 — mechanical sweeps (cube renames, dropped columns, dropped filters) + retire-sequencing + BI audit routing. Current FE display is target state; no new viz, no new FE surfaces, no new product decisions in scope. Lives at [`qh_post_5066_rework_cross_fleet_routing.md`](qh_post_5066_rework_cross_fleet_routing.md). The §3 + §5 content below remains the dbt-side gap surface; the routing companion is what gets shared with the frontend-fleet for pickup.

### §3.1 — Local investigation blocker

The `artemis-quality-hub` repo is NOT cloned under any fleet member's `farm-artemis-data/<bot>/projects/` directory. Checked: bolton, joanna, peter. None have it. Without the repo, I can't perform direct grep / Read on the FE source code.

**Cross-fleet handoff to Erlich** — the following checks need to run against the FE repo. They're enumerated by impact severity:

### §3.2 — High-impact FE checks (likely breakage if missed)

**H1. Snowflake reader code referencing OLD cube aliases**

The 14 renamed cubes + 3 sunset patterns. Search the FE codebase (likely TypeScript / Python data-fetching modules) for these strings and verify they don't appear in raw SQL or table-name constants:

- `METRICS.EVM.daily_token_supply` → now `METRICS.EVM.daily_supply_metrics_chain_contract`
- `METRICS.EVM.daily_token_supply_chain` → now `METRICS.EVM.daily_supply_metrics_chain_asset_class`
- `METRICS.EVM.daily_token_metrics_chain` → now `METRICS.EVM.daily_transfer_metrics_chain_asset_class`
- `METRICS.EVM.daily_token_metrics_chain_token` → now `METRICS.EVM.daily_transfer_metrics_chain_contract`
- `METRICS.EVM.daily_token_metrics_chain_transfer_type` → now `METRICS.EVM.daily_transfer_metrics_chain_asset_class_transfer_type`
- `METRICS.EVM.daily_token_metrics_symbol` → now `METRICS.EVM.daily_transfer_metrics_symbol`
- `METRICS.EVM.daily_token_metrics_symbol_transfer_type` → now `METRICS.EVM.daily_transfer_metrics_symbol_transfer_type`
- `METRICS.EVM.daily_token_metrics_by_entity` → now `METRICS.EVM.daily_transfer_metrics_chain_protocol_transfer_type`
- `METRICS.EVM.daily_token_transfer_metrics` → now `METRICS.EVM.daily_transfer_metrics_chain_contract_transfer_type`
- `METRICS.EVM.daily_token_address_metrics` → now `METRICS.EVM.daily_transfer_metrics_chain_contract_address_transfer_type`
- `METRICS.EVM.daily_token_fees` → now `METRICS.EVM.daily_fees_metrics_chain_asset_class`

**H2. Column references on supply cubes that no longer exist**

If the FE reads supply cube columns directly (bypassing the comparison views), these legacy column names are GONE:

- `supply_usd_scrubbed` → derived in QH layer; if FE needs circulating, read `nextgen_scrubbed_value` from `agg_comparison_chain_contract_date` or compute via `total_supply_usd - bridged_supply_usd - treasury_supply_usd - premint_supply_usd - peg_stability_supply_usd - wrap_mint_supply_usd`
- `supply_usd_raw` → renamed to `total_supply_usd`
- `supply_native_scrubbed` → same — derived via `circulating_residual('supply_native')` macro at QH layer
- `supply_native_raw` → renamed to `total_supply_native`
- `holder_count_scrubbed` → derived; renamed to `total_holders` at the raw end
- `holder_count_raw` → renamed to `total_holders`
- `holder_count_dust_filtered` → **dropped entirely** per #4988 (no replacement; dust threshold abandoned)

**H3. `token_asset_class` column reads on token-grain cubes**

Phase 2 dropped `token_asset_class` from output grain on 7 token-grain cubes (`chain_contract`, `chain_contract_transfer_type`, `chain_contract_address_transfer_type`, `symbol`, `symbol_transfer_type`, `chain_protocol_transfer_type`, `chain_protocol`). The column was a universe filter, not a partition dim — it lives at the source-CTE level via `legacy_all_filter` macro now. Any FE code WHERE-filtering on `token_asset_class` against these cubes will get a column-not-found error.

Phase 1 chain-grain cubes (`chain_asset_class`, `chain_asset_class_transfer_type`) KEEP `token_asset_class` in grain — fine to filter on those.

### §3.3 — Medium-impact FE checks (degraded output if missed)

**M1. New entity-family cubes — does FE have a reader?**

3 NEW cubes from #5066 Phase 5:
- `METRICS.EVM.daily_transfer_metrics_chain_protocol`
- `METRICS.EVM.daily_transfer_metrics_protocol`
- `METRICS.EVM.daily_transfer_metrics_protocol_transfer_type` (nextgen-only)

These are diagnostic / coverage-extension cubes. If FE doesn't currently have a per-protocol drilldown surface, no breakage — but a feature opportunity. If FE expects to display these (per any pre-#5066 product spec), needs new reader code.

**M2. Standalone comparison views — direct reads needed**

9 NEW comparison views (the chain_protocol / protocol / protocol_transfer_type families) are STANDALONE (not pivoted into SSOT). If FE expects per-protocol drift signals, it must read these views directly:

- `CORE.QUALITY_HUB.vw_comparison_stablecoin_{transfer_volume,transfer_count,dau}_chain_protocol`
- `CORE.QUALITY_HUB.vw_comparison_stablecoin_{transfer_volume,transfer_count,dau}_protocol`
- `CORE.QUALITY_HUB.vw_comparison_stablecoin_{transfer_volume,transfer_count,dau}_protocol_transfer_type`

Same direct-read pattern applies to the existing `_chain_transfer_type` + `_by_entity` + `_fees` standalone views.

**M3. Component column display — feature opportunity, not breakage**

Supply cubes now expose explicit `bridged_*`, `treasury_*`, `premint_*`, `peg_stability_*`, `wrap_mint_*` columns. If FE wants to surface a "supply breakdown" view (e.g., a stacked bar showing total + each excluded component), the data is now available at the cube layer — no need for FE-side derivation.

If FE only needs the rolled-up circulating number, read `nextgen_scrubbed_value` from the SSOT cube — no FE change needed.

### §3.4 — Low-impact FE checks (cosmetic)

**L1. Dashboard / saved-query references** — any BI dashboard with hardcoded table names or column names from the old surface will break. Erlich should audit Looker / Tableau / Hex saved queries against the rename list in §3.2.

**L2. parity_status accepted values** — FE display of parity_status string should handle the existing 4-value set: `{parity_warn, parity_drift_known, pending_phase_2, nextgen_only}` — unchanged.

---

## §4 — Recommended work plan (ordered)

### Phase A: dbt-side cleanup (data fleet only)

**A1. Stale-doc-comment sweep (small PR, mechanical)**

Sweep stale OLD-cube-name doc-comments in QH view headers. From §1.4 + the broader grep:

- ~10 QH view file headers reference OLD cube names in `Sources:` blocks (e.g., `agg_daily_evm_token_metrics_chain_token` should be `agg_daily_evm_transfer_metrics_chain_contract`)
- Stale parity sibling refs in some headers (parity cubes were retired)
- Stale `agg_daily_evm_token_supply` references in `vw_comparison_stablecoin_supply.sql:14,21,23` + `vw_comparison_stablecoin_tokenholder_count.sql:12,28`

These are doc-only — no compile impact — but they confuse future readers about the current shape. Single mechanical sed PR, low risk.

**A2. SSOT cube + whitelist stale-p2p cleanup (small PR, mechanical)**

- `agg_comparison_chain_contract_date.sql:248` — remove `'stablecoin_transfer_volume_p2p'` from the headline-status CASE list (sunset metric, dead code)
- `_comparison.yml:962` — remove `stablecoin_transfer_volume_p2p` from the SSOT's metric `accepted_values` whitelist

Fold into the same PR as A1 since both are post-sunset cleanup.

**A3. Documentation file refresh (separate PR, broader scope)**

Several doc files describe OLD column shapes / OLD cube names. Candidates for refresh (in priority order):

- `flavors/scrubbed.md` — references `supply_usd_scrubbed` shape; should redirect to component-enumeration via `circulating_residual` macro
- `flavors/raw.md` — references `supply_usd_raw` column-naming convention; should note the supply-side supersession
- `nextgen_architecture/supply_methodology_audit.md` — extensive old-shape Lens — needs a "post-#4988 supersession" banner pointing at the new shape
- `quality_hub_failure_stack_flavors.md` — references `supply_usd_scrubbed` deltas; either update with new circulating semantic or add a "circa #4988" anchor
- `gaps/dedicated_tokenholder_count_cube.md` — describes the three-flavor ladder shape that no longer applies; should reframe to the component-enumeration shape
- `protocol_contracts_unified_design.md` — line 573 references `supply_scrubbed_usd` column on the cube; outdated

Scope this as a follow-up to A1/A2 — large surface, but no production impact.

### Phase B: Cross-fleet handoff (Erlich)

**B1. FE Snowflake reader audit (artemis-quality-hub)**

Erlich runs the §3.2 rename + column-drop checks against the FE codebase. Expected output: a list of FE files needing rename + a list of FE files reading dropped columns that need new derivation logic OR a switch to reading `nextgen_scrubbed_value` from the SSOT cube.

**B2. New entity-family cube + comparison-view exposure decision (Erlich + Chris)**

Decide whether to:
- (a) Add FE display surface for per-protocol drilldown (read the 9 new STANDALONE comparison views directly), or
- (b) Defer — let the cubes ship to prod for ad-hoc analyst use only; FE display follows on a later sprint

This is a product decision, not a technical one.

**B3. Component-column display decision (Erlich + Chris)**

Decide whether the supply-breakdown components (bridged / treasury / premint / peg_stability / wrap_mint) should surface in the FE as a breakdown view. If yes, this is a new FE feature (with data ready). If no, the components stay diagnostic / cube-layer only.

### Phase C: BI / dashboard / saved-query audit (downstream)

Out of scope for data fleet — Erlich coordinates with whoever owns BI dashboards / saved queries. Use the rename list in §3.2 as the audit checklist.

---

## §5 — Cross-fleet vs data-fleet items

| Item | Owner | Type |
|---|---|---|
| §A1 stale-doc-comment sweep | Joanna (data) | dbt PR — mechanical |
| §A2 SSOT + whitelist p2p cleanup | Joanna (data) | dbt PR — mechanical |
| §A3 doc-file shape refresh | Joanna (data) | dbt PR — substantive |
| §B1 FE Snowflake reader audit | Erlich (FE) | artemis-quality-hub PR |
| §B2 new entity cube FE surface decision | Erlich + Chris | product decision |
| §B3 component-column display decision | Erlich + Chris | product decision |
| §C BI / dashboard audit | Erlich (cross) | non-PR audit |

**Investigation only — no code changes shipped from this report.** Chris ratify the rework scope (especially §A3 doc refresh + §B2/§B3 product decisions) before any PR fires.

---

## §6 — Cross-references

- [`decisions/metrics_naming_and_grain_conventions.md`](decisions/metrics_naming_and_grain_conventions.md) — current naming convention + supply-cube component-enumeration callout
- [`decisions/2026-05-20-supply-holders-component-enumeration.md`](decisions/2026-05-20-supply-holders-component-enumeration.md) — Workstream B ratify
- [`sunset_decisions_log.md`](sunset_decisions_log.md) — `_p2p` / `_artemis` sunset rationale + the post-#5066 cleanup tombstone
- [`pipeline_arms.md`](pipeline_arms.md) — 3-arm framework
- [`flavors/README.md`](flavors/README.md) — flavor-pair design (transfer-side only post-#4988)
- `macros/comparison/circulating_residual.sql` — circulating derivation macro (single source of truth)
- [`metrics_tables_overview.md`](metrics_tables_overview.md) — Bolton's current cube directory

---

## §7 — Multi-lens enrichment (2026-05-24, post-2026-05-21 Erlich-fleet QH-consumption audits)

Durable architectural content folded in from the 2026-05-21 multi-lens QH-consumption audit (Erlich synthesis, Gilfoyle L1 cubes, Damodaran L1.5 comparison tables, Jian-Yang L2 frontend, Issey L3 UX). Extends §3 and §4 rather than replacing — Joanna's gap report is correct as far as it goes; these chunks add surface that didn't make her first cut.

### §7.1 — §3 extension: four-layer FE absorption shape map

§3.2 enumerates rename strings + column drops but never names the four absorption layers between SQL projection and chart render: (1) SQL projection — `queries.ts` + `CubeRow`; (2) bundle layer — `ChartItem` / `ChartPoint` / `ChartSpec` carry per-arm columns hard-coded today; (3) series layer — `ComparisonSeries` / `SOURCE_RANK` map; (4) render layer — Highcharts `<ComparisonChart>` substrate (lens-v4). The post-#5066 rename cascade touches **layers 1+2 simultaneously** because per-arm column names are inlined into `CubeRow` and the SELECT clause. Recommend FE adopt a `SOURCE_COLUMN` projection map (one config file, one line per rename) before the next rename cycle lands. Cites `jian-yang/planning/2026-05-21-qh-consumption-lens2-frontend-architecture.md §1.3, §6`.

### §7.2 — §3.3 (M3) extension: long-vs-wide emission preference

§3.3 frames "components ready at cube layer" without naming the long-vs-wide emission question that determines whether B3 (product decision on component display) is mechanical or schema-changing. The metric-vocab extension shape (synthesis §2a) — `'stablecoin_supply_circulating'`, `_bridged`, `_treasury`, etc. as `metric` discriminator values, NOT new columns — was the ratified Erlich-α design. Long-emission absorbs cleanly into existing `ChartItem` shape; wide-emission (~22 columns per row) forces both dbt and FE edits per future component. Surface this fork in §3.3 so B3 decision isn't made by the implementer downstream. Cites `erlich/planning/2026-05-21-qh-consumption-multilens-synthesis.md §2a + §3 Phase 1`, `jian-yang/planning §6 (strongly prefers long)`.

### §7.3 — NEW §3.5: dbt-side downstream consumer surface beyond comparison views

§3.2 enumerates Snowflake-FQN consumers but only the QH FE. The post-#5066 rename surface also touches: (a) per-cube `schema.yml` `accepted_values` tests and `unique`/`not_null` selectors keyed on column names; (b) `dim_metric_catalog` if it carries cube-name-prefixed entries (out-of-scope here but flag); (c) iceberg / databricks-share exports (per Gilfoyle 2026-05-19 cross-fleet column-rename audit memory + the pre-Arbitrum iceberg consumer repoint PR #5064); (d) Dagster asset definitions if any reference legacy column names in selectors. Add a sweep checklist or explicit "out-of-scope, owner=X" tombstone for each. Cites `damodaran/planning/2026-05-21-qh-consumption-lens1.5-comparison-tables.md §Issue 1`, `gilfoyle/planning/2026-05-21-qh-consumption-lens1-metrics-cubes.md §6 chain-expansion gaps`.

### §7.4 — NEW §3.6: pre-Arbitrum symbol-grain key risk

Joanna's gap report is post-#5066-rename-focused but doesn't surface the pre-Arbitrum architectural risk both L1 + L1.5 flagged: the Phase 2 symbol-grain views hardcode `chain='ethereum'` because `agg_daily_evm_transfer_metrics_symbol` is chainless; on Arbitrum onboard, USDC/USDT cross-chain rows collapse to one symbol-row with wrong-chain attribution propagating into SSOT. Add a §3.6 entry referencing followup #5037 + Damodaran's three fix-paths (filter to ETH, drop from SSOT to STANDALONE, redesign key). This belongs in the gap report because it's the SAME post-#5066 surface that QH FE will pull from. Cites `damodaran/planning §Issue 4 + §Cross-Flavor Join Coherence`, `gilfoyle/planning §6c`.

### §7.5 — §A3 extension: stale-doc inventory beyond the 6 named files

§A3 enumerates 6 doc files for refresh. Multi-lens synthesis §7 + Gilfoyle audit identify additional surfaces that should fold into A3 (or split into A3a-b): `metrics_tables_overview.md` (per-cube directory needs Phase 5 entries with new column shapes); `INDEX.md` "START HERE" needs the new component-enumeration doc cross-link (already added by #5123); `flavors/README.md` should explicitly call out the supply-side departure from `_raw`/`_scrubbed`; `decisions/2026-05-20-supply-holders-component-enumeration.md` ratify framing — extend with the long-vs-wide emission decision boundary. Cites `erlich/planning §7 (Memory + canonical doc updates)`.

### §7.6 — Cross-fleet pre-Arbitrum gates Joanna's gap report didn't surface

Two additional pre-Arbitrum operational gates from Gilfoyle L1 §6 worth pinning in the work plan (not blocking #5121's mechanical sweeps, but blocking the same Arbitrum onboarding window):
1. **`metrics_enabled_chains()` macro still ETH-only** — 1-line edit at Lumbergh-ratify time. Blocks Arbitrum data from emitting through the multi-chain-ready surface.
2. **CG canonical-overrides seed coverage for arbitrum stablecoins not audited pre-rollout** — arbitrum analogues to the ETH-side CG-absent stablecoins (M, ANGLE_USD) silently zero `total_supply_usd` if not pre-seeded. The pre-rollout chain coverage gate research issue (dbt#4922, filed 2026-05-20) frames the systemic fix; arbitrum is the empirical first test.

Cites `gilfoyle/planning §6a-d`, `dbt#4922`.
