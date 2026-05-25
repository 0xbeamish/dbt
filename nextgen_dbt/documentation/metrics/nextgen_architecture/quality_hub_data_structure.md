---
title: Quality Hub data structure — durable architecture reference
description: Canonical reference for the Quality Hub data model. Consolidates the two-asset SSOT design (WIDE diff/status + LONG all-sources), the per-grain SSOT design space, the post component-enumeration supply shape, the circulating semantic, and the cross-fleet boundary with the artemis-quality-hub frontend.
audience: data fleet authors (cube + comparison view + SSOT design) and FE fleet (artemis-quality-hub consumers)
last_updated: see commit history
---

# Quality Hub data structure

Canonical durable reference for the QH data model. Owns the architectural picture; per-cube inventory lives in [`../metrics_tables_overview.md`](../metrics_tables_overview.md), per-naming convention lives in [`../decisions/metrics_naming_and_grain_conventions.md`](../decisions/metrics_naming_and_grain_conventions.md), per-flavor-pair design lives in [`../flavors/README.md`](../flavors/README.md).

---

## §1 — Two-asset SSOT architecture

The QH surface that FE consumers read from is built on **two durable assets** linked by a shared `(run_date, block_date, chain, contract_address)` key. Each asset is purpose-built for a different access pattern; together they cover both the diff/status drill-down and the chart-feed all-sources display.

### §1.1 — WIDE asset — diff/status drill-down

**Today's implementation:** `agg_comparison_chain_contract_date` (contract grain) + sibling `agg_comparison_chain_date` (chain grain) + `agg_comparison_homepage` (top-of-funnel rollup).

```
grain: (run_date, block_date, chain, contract_address, metric)

columns (illustrative):
  legacy_value, nextgen_scrubbed_value, nextgen_raw_value, external_value
  abs_diff_legacy_vs_scrubbed, rel_diff_legacy_vs_scrubbed, status_legacy_vs_scrubbed
  abs_diff_legacy_vs_raw,      rel_diff_legacy_vs_raw,      status_legacy_vs_raw
  abs_diff_scrubbed_vs_raw,    rel_diff_scrubbed_vs_raw,    status_scrubbed_vs_raw
  abs_diff_raw_vs_external,    rel_diff_raw_vs_external,    status_raw_vs_external
  status_overall, parity_status, tolerance_relative, tolerance_absolute, direction
```

**Optimized for:** "which (chain, contract, metric) is drifting today, and by how much?" — the operator-facing drill-down. Wide pivot makes the row a self-contained drift-card: one row, all sources side-by-side, all diff axes pre-computed, one headline status.

**Source:** `UNION ALL` of the `vw_comparison_stablecoin_<metric>` per-metric long-form views, then pivot by `source`. Pivot membership is intentional — only views whose natural grain matches the SSOT key `(block_date, chain, contract_address, metric)` get folded in (see §3).

### §1.2 — LONG asset — chart-feed all-sources display

**Today's implementation:** does NOT exist as a materialized asset. The LONG shape lives EPHEMERALLY as the `all_sources` CTE inside `agg_comparison_chain_contract_date.sql` (line 40 onward) — `UNION ALL` of the per-metric views — but it's pivoted away in the next CTE and never lands as a queryable surface.

**The gap:** FE consumers wanting a chart-feed (e.g., "draw three lines for `legacy`, `nextgen_scrubbed`, `nextgen_raw` over time for this `(chain, contract, metric)`") have two options today, neither great:

1. Read the WIDE SSOT and un-pivot client-side (3-4 columns → 3-4 rows per source). Awkward; couples the FE to the WIDE column shape.
2. Read each `vw_comparison_stablecoin_<metric>` view directly and `UNION ALL` client-side. Couples the FE to the per-metric view inventory + makes adding a new metric a 2-fleet coordination.

**Recommended shape (proposal — needs ratify):**

```
grain: (run_date, block_date, chain, contract_address, metric, source)

columns:
  value::float                          -- the per-source value
  parity_status::varchar
  tolerance_relative::float, tolerance_absolute::float, direction::varchar
  -- optional diagnostics
  abs_diff_vs_lg::float, rel_diff_vs_lg::float, status::varchar
```

Linkable to the WIDE SSOT via shared `(run_date, block_date, chain, contract_address, metric)` 5-tuple — same materialization cadence + same `run_date` snapshot semantic.

**Implementation sketch:** the cleanest path is a sibling cube `agg_comparison_chain_contract_date_long` that incrementalizes the existing `all_sources` UNION-ALL block on the same `run_date` delete+insert cadence. View-form is also viable if FE can tolerate query-time recomputation (cheap; the underlying comparison views cap at 90 days trailing).

This is the **#5037 per-grain SSOT followup's** key shape question for the contract-grain SSOT; protocol-grain + symbol-grain + transfer_type-grain LONG SSOTs would follow the same pattern when their WIDE siblings ship.

---

## §2 — Per-grain SSOT design space

The contract-grain WIDE SSOT today is `agg_comparison_chain_contract_date`. The chain-grain WIDE SSOT today is `agg_comparison_chain_date`. Other grains are STANDALONE — comparison views materialize directly without a pivoting cube above them.

### §2.1 — Why grains stay STANDALONE

The SSOT cubes' uniqueness contracts are explicit: `(block_date, chain, contract_address, metric)` for the contract-grain SSOT, `(block_date, chain, metric)` for the chain-grain SSOT. A view whose natural grain key adds a dimension OUTSIDE that set can't be pivoted in without either (a) collapsing the extra dim via SUM (semantically wrong for non-additive metrics like DAU), or (b) encoding the extra dim into a sentinel `contract_address` value (conflates dimensions, commits future SSOT pivots to a coupling they'd have to unwind).

The Option C precedent (Chris ratify tg 6036): when an extra-dim view shows up, keep it STANDALONE. FE reads it directly. The deferred design question is whether to spin up a NEW SSOT cube at the extra-dim grain when a critical mass of standalone views accumulates there.

### §2.2 — Current standalone-view inventory by grain

| Grain | Standalone views | Followup issue |
|---|---|---|
| `(chain, contract_address, labeled_transfer_type)` | `vw_comparison_stablecoin_{transfer_volume,transfer_count,dau}_chain_transfer_type` | #5012 |
| `(chain, artemis_protocol_id, labeled_transfer_type)` | `vw_comparison_stablecoin_{transfer_volume,transfer_count,dau}_by_entity` | #4990 |
| `(chain, artemis_protocol_id)` | `vw_comparison_stablecoin_{transfer_volume,transfer_count,dau}_chain_protocol` | #5037 |
| `(artemis_protocol_id)` chainless | `vw_comparison_stablecoin_{transfer_volume,transfer_count,dau}_protocol` | #5037 |
| `(artemis_protocol_id, labeled_transfer_type)` chainless | `vw_comparison_stablecoin_{transfer_volume,transfer_count,dau}_protocol_transfer_type` | #5037 |
| `(chain)` fees | `vw_comparison_stablecoin_fees` | n/a — fees-grain doesn't fit chain×contract SSOT (no `contract_address`) |

**Open design questions** (tracked in #5037):
- When does a grain earn its own WIDE SSOT? Critical mass = how many standalone views?
- Should the LONG asset (§1.2) be per-grain too, or one unified LONG cube with a `grain_descriptor` column?
- For chainless cubes (`symbol`, `protocol`, `protocol_transfer_type`), the SSOT key needs to omit `chain` — does that require a separate SSOT, or can a single SSOT carry NULL `chain` for chainless rows?

### §2.3 — Chain-grain SSOT (`agg_comparison_chain_date`)

Mirrors the contract-grain SSOT pattern at one-coarser granularity. Pivots `vw_comparison_stablecoin_{transfer_volume_all,transfer_count,supply,dau,tokenholder_count}` aggregated to `(chain, date)`. Used for top-of-funnel "is this chain healthy today?" surfaces.

---

## §3 — Supply cube shape — component-enumeration

The supply-side cubes (`agg_daily_evm_supply_metrics_chain_contract` + `agg_daily_evm_supply_metrics_chain_asset_class`) departed from the transfer-side `_raw` / `_scrubbed` flavor pair in the wide-cube redesign. Instead they ship a **component-enumeration** shape: an explicit total + N locked component columns, where circulating is DERIVED at the comparison-view layer.

### §3.1 — Cube columns

```
total_supply_usd, total_supply_native, total_holders
bridged_supply_usd, bridged_supply_native, bridged_holders
treasury_supply_usd, treasury_supply_native, treasury_holders
premint_supply_usd, premint_supply_native, premint_holders
peg_stability_supply_usd, peg_stability_supply_native, peg_stability_holders
wrap_mint_supply_usd, wrap_mint_supply_native, wrap_mint_holders
```

5 components × 3 measures + 3 totals = 18 numeric columns. The 5 components match `scrubbed_exclusion_contract_types()` 1:1 — each component maps to one canonical `(contract_type, relationship_type)` pair.

The chain-grain supply cube drops the `_native` family (cross-token denomination mix at chain grain is meaningless).

### §3.2 — Circulating derivation

Single source of truth at `macros/comparison/circulating_residual.sql`:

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

Where `<suffix>` ∈ `{supply_usd, supply_native, holders}`. Invoked in:
- `vw_comparison_stablecoin_supply.sql` (contract-grain comparison, nextgen_scrubbed arm)
- `vw_comparison_stablecoin_tokenholder_count.sql` (holders flavor, nextgen_scrubbed arm)
- `agg_comparison_chain_date.sql` (chain-grain SSOT, holders_nextgen_scrubbed arm)

### §3.3 — Circulating semantic — legacy ↔ nextgen comparison

The legacy arm reads `stablecoin_supply` from `agg_daily_stablecoin_breakdown_with_labels_silver` (via the `stablecoin_metrics_automatic_labels` macro). That column ALREADY excludes reserve addresses by legacy methodology — the legacy value IS already circulating-style.

So the comparison maps:
- `legacy_value` ← legacy circulating (zeroed via legacy macro)
- `nextgen_scrubbed_value` ← derived circulating (`total - 5 components`)
- `nextgen_raw_value` ← `total_supply_usd` (full universe, diagnostic)
- `external_value` ← CG `price_usd × circulating_supply` (vendor circulating)

The `_legacy_vs_scrubbed` diff axis IS the circulating-vs-circulating parity check. The `_legacy_vs_raw` axis surfaces the gap between full universe and legacy-zeroed; the `_scrubbed_vs_raw` axis surfaces the gap between derived circulating and full universe (i.e., the sum of the 5 excluded components).

### §3.4 — Adding a new component

A future 6th component lands by:
1. Adding a new `EXISTS` clause to `vw_evm_address_balances_enriched` (the upstream view's component-labeling stack)
2. Adding new columns (`<new>_supply_usd`, `<new>_supply_native`, `<new>_holders`) to both supply cubes' aggregation
3. Editing `circulating_residual.sql` to subtract the new component
4. Cube cluster-key + schema.yml entries follow conventions

The 5-component set is locked but extensible. See [`../decisions/2026-05-20-supply-holders-component-enumeration.md`](../decisions/2026-05-20-supply-holders-component-enumeration.md) for the ratify framing.

### §3.5 — Where the old shape went

The legacy `supply_usd_scrubbed` + `supply_usd_raw` + `holder_count_scrubbed` + `holder_count_raw` + `holder_count_dust_filtered` shape is superseded entirely. Mapping:

| Old column | New equivalent |
|---|---|
| `supply_usd_raw` | `total_supply_usd` (full universe) |
| `supply_usd_scrubbed` | `circulating_residual('supply_usd')` macro at QH layer |
| `supply_native_raw` | `total_supply_native` |
| `supply_native_scrubbed` | `circulating_residual('supply_native')` macro |
| `holder_count_raw` | `total_holders` |
| `holder_count_scrubbed` | `circulating_residual('holders')` macro |
| `holder_count_dust_filtered` | **DROPPED** — `$0.005` dust threshold abandoned as an arbitrary legacy-imitation; no replacement |

FE consumers reading the dropped columns directly will need to either (a) read `nextgen_scrubbed_value` from `agg_comparison_chain_contract_date` (which delivers the circulating already) or (b) replicate the `circulating_residual` arithmetic in FE code.

---

## §4 — Transfer-side flavor pair (preserved)

The supply-cube departure from `_raw` / `_scrubbed` did NOT extend to the transfer-side cubes. Per Chris rule (d), transfer cubes keep the paired-column flavor design:

- `transfer_volume_usd_raw` + `transfer_volume_usd_scrubbed`
- `transfer_count_raw` + `transfer_count_scrubbed`
- `unique_senders_raw` + `unique_senders_scrubbed`
- (and parallel `_native` siblings where applicable)

`_raw` = full universe; `_scrubbed` = legacy `_all` arm filter recreation (`amount_usd_legacy > 0` AND `labeled_transfer_type NOT IN ('mint','burn')` for transfer-volume + count; STRICT-A `(amount_usd > 0 OR amount_native > 0) AND NOT mint/burn` for DAU).

Filter set documented at [`../flavors/scrubbed.md`](../flavors/scrubbed.md). The `_artemis` and `_p2p` arms are sunset entirely from nextgen consumption (see [`../sunset_decisions_log.md`](../sunset_decisions_log.md)).

---

## §5 — Asset class verdict — selective KEEP vs DROP

`token_asset_class` survives in the grain selectively:

- **KEPT** on chain-grain cubes (`agg_daily_evm_transfer_metrics_chain_asset_class`, `agg_daily_evm_transfer_metrics_chain_asset_class_transfer_type`, `agg_daily_evm_supply_metrics_chain_asset_class`, `agg_daily_evm_fees_metrics_chain_asset_class`). Reason: at chain grain, asset_class is the partitioning dimension — without it, the cube collapses to a single chain × date row and the multi-asset slicing is lost.

- **DROPPED** on token-grain cubes (the 10 cubes carrying `contract` or `symbol` or `protocol` in grain). Reason: at token grain, asset_class is derivable from `gold_protocol_contracts.asset_class` (each contract has exactly one asset_class) — so it's a redundant column, not a partitioning dim. The universe-filter role (`asset_class = 'stablecoin'`) migrates to the source-CTE level via the `legacy_all_filter` macro.

Downstream consumers reading token-grain cubes must NOT filter `WHERE token_asset_class = '...'` — the column doesn't exist. Filter by joining to `gold_protocol_contracts` if needed.

---

## §6 — Display label retention (followup)

Display columns (`token_symbol`, `protocol_code`, `protocol_name`) are KEPT on the relevant cubes today, pending dim-infrastructure maturity. Open followup: when the dim layer ships a guaranteed-current resolution, the display columns can drop from the cubes and be re-joined at query time. See followup #5061.

The display columns are NOT in the metric_hash (they're a 1-to-1 derivative of the grain-key dims), so SCD2 drift on those values doesn't trigger cube refreshes. A protocol rebrand re-attributes lookback-window rows; rows outside the lookback retain old attribution until full-refresh.

---

## §7 — Frontend boundary — cross-fleet

### §7.1 — What FE reads

The artemis-quality-hub FE consumes:

1. **WIDE SSOT cubes** — `CORE.QUALITY_HUB.agg_comparison_chain_contract_date` (+ chain-grain sibling, homepage rollup) for the headline drill-down surface
2. **STANDALONE comparison views directly** — `CORE.QUALITY_HUB.vw_comparison_stablecoin_*_{by_entity,chain_transfer_type,fees,chain_protocol,protocol,protocol_transfer_type}` for the dim-specific drilldowns
3. **(future) LONG SSOT** — for chart-feed all-sources display, once §1.2 ships

### §7.2 — Data-fleet → FE-fleet handoff items

What the data fleet ships:
- The SSOT cubes + their schema (column inventory, grain, materialization cadence)
- The standalone comparison views + their alias / column / source convention
- The `parity_status` value set: `{parity_warn, parity_drift_known, pending_phase_2, nextgen_only}` (FE renders unratified badge on `pending_phase_2`)
- The `status_*` value set: `{pass, warn, fail, info, unavailable, legacy_missing, parity_missing, external_missing}` (FE color-codes accordingly)

What the FE fleet handles:
- Snowflake reader code (table-name constants + column-name strings)
- Display logic for the drill-down surface
- Chart-feed rendering (will need rework when LONG SSOT lands)
- Dashboard / saved-query audit when cube renames ship

### §7.3 — Current cross-fleet open items

- FE Snowflake reader audit against the post-#5066 rename list — see [`../gaps/qh_post_5066_rework.md`](../gaps/qh_post_5066_rework.md) §3.2
- Two product decisions queued: new entity-cube FE surface (per-protocol drilldown) + component-column breakdown display
- BI / dashboard / saved-query audit — out of data-fleet scope; Erlich coordinates

---

## §8 — Followup issues

Open issues that touch this architecture:

| Issue | Topic | Where it lands in this doc |
|---|---|---|
| #5037 | Per-grain SSOT design — when does a grain earn its own WIDE/LONG SSOT? | §2 |
| #5014 | FX classification — non-USD-peg + RWA stablecoin pricing path | not in this doc; see [`../legacy_methodology/pricing_waterfall.md`](../legacy_methodology/pricing_waterfall.md) |
| #4990 | by_entity SSOT design — when to spin up a protocol-grain SSOT | §2.1, §2.2 |
| #5012 | chain × transfer_type SSOT — when to spin up a transfer-type-grain SSOT | §2.1, §2.2 |
| #5061 | Display-label dim infrastructure — eventual drop of token_symbol / protocol_code / protocol_name from cubes | §6 |

---

## §9 — Cross-references

- [`../decisions/metrics_naming_and_grain_conventions.md`](../decisions/metrics_naming_and_grain_conventions.md) — naming convention + grain vocabulary + asset_class verdict
- [`../decisions/2026-05-20-supply-holders-component-enumeration.md`](../decisions/2026-05-20-supply-holders-component-enumeration.md) — supply component-enumeration ratify
- [`../gaps/qh_post_5066_rework.md`](../gaps/qh_post_5066_rework.md) — current gaps + work plan (mechanical doc sweeps + cross-fleet handoff items)
- [`../flavors/README.md`](../flavors/README.md) — transfer-side `_raw` / `_scrubbed` flavor-pair design
- [`../flavors/scrubbed.md`](../flavors/scrubbed.md) — `_scrubbed` filter set spec
- [`../sunset_decisions_log.md`](../sunset_decisions_log.md) — `_p2p` / `_artemis` sunset rationale + the post-#5066 cleanup tombstone
- [`../pipeline_arms.md`](../pipeline_arms.md) — 3-arm framework
- [`../legacy_methodology/pricing_waterfall.md`](../legacy_methodology/pricing_waterfall.md) — CG-first waterfall + non-USD-peg / RWA coverage gaps
- [`../metrics_tables_overview.md`](../metrics_tables_overview.md) — per-cube inventory
- [`./supply_methodology_audit.md`](./supply_methodology_audit.md) — layer-by-layer audit of the EVM supply pipeline (L0→L10)
- `macros/comparison/circulating_residual.sql` — circulating derivation macro (single source of truth)
- `models/quality_hub/migration_validation/CLAUDE.md` — three-way contract vocabulary (`legacy` / `parity` / `nextgen` / `external`)

---

## §10 — Multi-lens enrichment (2026-05-24, post-2026-05-21 Erlich-fleet QH-consumption audits)

Durable architectural content folded in from the 2026-05-21 multi-lens QH-consumption audit (Erlich synthesis, Gilfoyle L1 cubes, Damodaran L1.5 comparison tables, Jian-Yang L2 frontend, Issey L3 UX). Each chunk references the section it logically extends.

### §10.1 — §1.2 extension: ratified LONG-asset emission shape

§1.2 leaves the LONG-asset emission format open. The 2026-05-21 multi-lens ratify locked **metric-vocab extension** as the canonical shape: same WIDE+LONG cubes; new metric values (`stablecoin_supply_circulating`, `_bridged`, `_treasury`, `_premint`, `_peg_stability`, `_wrap_mint` — and the parallel set for `stablecoin_tokenholder_count`) UNION into existing comparison views and SSOT. This avoids both the wide-column explosion (~22 cols added per row) and per-component standalone-view sprawl. Pin as a §1.2.1 sub-section so future readers don't re-debate. Cites `erlich/planning/2026-05-21-qh-consumption-multilens-synthesis.md §2a "What stays vs what changes" + §3 Phase 1`.

### §10.2 — §2 extension: per-grain SSOT critical-mass framing

§2.1 frames "when does a grain earn its own WIDE SSOT" as open. The synthesis carries a critical-mass framing worth pinning: **3+ standalone comparison views at a grain → consider spinning a WIDE SSOT**. Protocol-grain + protocol_transfer_type-grain hit this threshold via #5066's three new cube families. Add a §2.4 with the threshold + recommend filing the protocol-grain SSOT design (Option C precedent applied recursively — same wide-pivot shape, different key). Tracks alongside #5037 / #4990 / #5012 follow-ups in §8. Cites `erlich/planning §2.1 "When does a grain earn its own SSOT"`.

### §10.3 — §3 extension: dual-asset access-pattern rationale (WHY 2, not 1)

§3 documents the cube column shape but not the FE access pattern that drives *why* dual-asset (wide diff + long all-sources) is necessary. The wide-asset answers "which (chain, contract, metric) is drifting" — drives the snapshot table + dual-SeverityChip (L↔S + R↔D). The long-asset answers "draw the time-series of all sources for this (chain, contract, metric)" — drives the per-row drilldown chart. **The two roles are mutually exclusive UX questions**; collapsing to one asset forces client-side reshape every render. Add a §3.6 (or §7.4) access-pattern subsection so the durable doc explains *why* the asset count is 2, not 1. Cites `issey/planning/2026-05-21-qh-consumption-lens3-ux-akhil-reference.md §1.5 + §3 (operator narrative)`, `jian-yang/planning/2026-05-21-qh-consumption-lens2-frontend-architecture.md §1.6 + §3.4`.

### §10.4 — §3 extension: circulating-residual macro invariant + component-add extension discipline

§3.2 shows the supply-component macro formula but not the invariant it enforces (sum of components must equal `total - circulating`, modulo non-USD-peg residuals from #5015 COALESCE guard). Add the mutation-resistance test discipline: **the macro is the SSOT for the subtraction**; modifying it without `components.length` change breaks the invariant. Pin the discipline alongside §3.4 extension steps — every new component MUST add to (a) source-view EXISTS clauses, (b) cube columns, (c) `circulating_residual.sql`, (d) `schema.yml` tests; missing any breaks the invariant silently. Cites `gilfoyle/planning/2026-05-21-qh-consumption-lens1-metrics-cubes.md §5b-c (COALESCE-with-native gap sweep — same architectural rigor)`, memory `feedback_mutation_resistance_in_consolidations.md`.

### §10.5 — §7 extension: cross-fleet reactive-to-dbt-parity absorption discipline

§7 documents the static handoff (what each fleet owns) but not the reactive discipline. The post-#5066 rename cascade (`status_lg_parity` → `status_lg_scrubbed` → `status_legacy_vs_scrubbed`) is the rhythm, not the exception. FE absorbs via a thin per-source/per-metric projection map (one config edit per rename). Document the discipline + name the absorption file paths so future FE work doesn't relearn this. Memory `feedback_frontend_reactive_to_dbt_parity.md` was ratified 2026-05-19 — surface in §7.4 as the durable cross-fleet operating discipline. Cites `jian-yang/planning §6 (Reactive-to-dbt-parity absorption patterns)`, memory `feedback_frontend_reactive_to_dbt_parity.md`.

### §10.6 — §6 extension: display-label retention + metric_hash invariant

§6 ratifies retaining `token_symbol` / `protocol_code` / `protocol_name` display columns until display-label dim infrastructure lands (#5061). Surface the invariant that makes this safe: **display columns are NOT in `metric_hash`** — they're emit-side enrichment, not part of the SSOT key. So mutating them produces no SCD2 churn, no consumer breakage. Add a §6.1 sub-section pinning the invariant so a future engineer doesn't second-guess the retention decision. Cites `gilfoyle/planning §6d (display-label metric_hash invariant note)`.
