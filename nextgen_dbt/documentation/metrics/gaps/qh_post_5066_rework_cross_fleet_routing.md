---
title: QH post-#5066 rework — cross-fleet routing (data-fleet ↔ frontend-fleet)
description: Routes the FE-side rework streams (§B1-C from the gap report) + retire/asset-removal coordination (artemis-quality-hub#704 ↔ dbt#5127) + the LONG-asset emission alignment open question (dbt#5123 §10.1). Companion to qh_post_5066_rework.md — reads as a self-contained cross-fleet routing artifact.
last_updated: see commit history
---

# QH post-#5066 rework — cross-fleet routing

## Context

The post-#5066 cube-rename cycle, paired with #4988 (supply component-enumeration), #5015 (COALESCE peg_currency guard), and #5119/#5120 (`vm_type` + `source_system` hardcodes), shifted the metrics layer + Quality Hub substantially. The data-fleet dbt-side work has landed:

- **dbt#5066** — 14 cube renames + 3 new entity-family cubes (chain_protocol, protocol, protocol_transfer_type)
- **dbt#5121** — durable gap report (current state + ordered work plan); folds in frontend-fleet multi-lens enrichment as §7
- **dbt#5123** — QH data-structure durable architecture reference; folds in frontend-fleet multi-lens enrichment as §10
- **dbt#5125** — §A1+A2 mechanical doc-comment + sunset `_p2p` cleanup
- **dbt#5126** — §A3 post-#4988 supersession banners on the pre-component-enumeration supply-shape docs

**Reframe constraint:** current FE display is target state. The cross-fleet work below is mechanical (sweeps, audits, retire sequencing) required to keep the current display functioning post-#5066. No new FE surfaces. No new viz. No new product decisions in scope.

Remaining work crosses the data-fleet → frontend-fleet boundary (Streams 1 + 2); Stream 3 is dbt-internal architecture work captured here for frontend-fleet visibility.

## Anchor docs

- [dbt#5121 §3](qh_post_5066_rework.md) — high/medium/low-impact FE checks against the rename + dropped-column list
- [dbt#5121 §7.1](qh_post_5066_rework.md#71--3-extension-four-layer-fe-absorption-shape-map) — four-layer FE absorption shape map: queries.ts → CubeRow → ChartItem → ComparisonSeries → render
- [dbt#5121 §7.3-§7.6](qh_post_5066_rework.md) — additional scope: dbt-side downstream consumers, pre-Arbitrum symbol-grain key risk, stale-doc inventory extensions, pre-Arbitrum operational gates
- [dbt#5123 §3, §6, §7](../nextgen_architecture/quality_hub_data_structure.md) — supply component-enumeration shape, display-label retention, FE boundary
- [dbt#5123 §10](../nextgen_architecture/quality_hub_data_structure.md#10--multi-lens-enrichment) — frontend-fleet ratify on LONG-asset emission (metric-vocab extension); per-grain SSOT critical-mass threshold; `circulating_residual` macro invariant; reactive-to-dbt-parity absorption discipline
- **artemis-quality-hub#704** — frontend-fleet retire ticket (consumer-side disconnect)
- **dbt#5127** — data-fleet asset removal ticket (upstream-side disconnect)

---

## Stream 1 — §B1-C FE-side rework

Five sub-items, each with deliverable shape + suggested role routing + dependencies + acceptance criteria. Role assignments are recommendations; the frontend-fleet lead routes per fleet strengths.

**Internal sequencing within Stream 1:** §B1.H1 (cube rename sweep) lands FIRST, since §B1.H2 (dropped-column reads) and §B1.H3 (filter sweep) reference cubes by name. Landing H1 first means H2/H3 sweeps run against the post-#5066 cube names — single migration instead of double.

### §B1.H1 — Snowflake reader code rename audit + sweep (high-impact)

**Deliverable:** sweep all FE Snowflake reader code (TypeScript / Python data-fetching modules + raw SQL fragments) for table-name strings referencing pre-#5066 cube aliases. Replace each old alias with its post-#5066 equivalent. The 11-cube rename map is enumerated in [dbt#5121 §3.2 H1](qh_post_5066_rework.md#321--high-impact-fe-checks-likely-breakage-if-missed).

Specifically `lib/hub/cross-source-checks/cube-supply.ts` carries the canonical post-#5066 cube-name string for the supply surface (the per-source fetcher pattern from artemis-quality-hub#688). Other per-source fetchers (`dune-supply.ts`, `legacy-supply.ts`) reference different upstream tables and are out-of-scope for the rename sweep.

**Role shape hint:** Snowflake schema reviewer for the discovery sweep; frontend implementation lead for the projection-map landing per dbt#5123 §10.5 reactive-to-dbt-parity discipline. Pair work — schema reviewer finds, frontend lead lands the projection-map config-file that absorbs both this rename and future ones uniformly.

**Dependencies on dbt-side:** none. dbt#5066 + #5125 + #5126 are merged. Cube aliases on `main` are the post-#5066 set.

**Acceptance criteria:**
- Zero references to any of the 11 pre-#5066 aliases (e.g. `METRICS.EVM.daily_token_supply`, `METRICS.EVM.daily_token_metrics_chain_token`) in FE source under `app/`, `lib/`, `db/`, or wherever Snowflake reader code lives.
- A `SOURCE_COLUMN` projection map config-file lands (per the dbt#5121 §7.1 recommendation) so the next rename cycle is a one-line config edit instead of a cross-file sweep.
- Snowflake `QUERY_HISTORY` over the next 7 days shows zero FE-bot reads of the old aliases.

### §B1.H2 — Column references on supply cubes that no longer exist (high-impact)

**Deliverable:** sweep FE reader code for direct column reads of supply-cube columns that were dropped in #4988:
- `supply_usd_scrubbed` → renamed concept; derived via `circulating_residual('supply_usd')` macro at the QH comparison-view layer. If FE needs circulating, read `nextgen_scrubbed_value` from `agg_comparison_chain_contract_date`.
- `supply_usd_raw` → renamed to `total_supply_usd` on the cube; `nextgen_raw_value` on the SSOT.
- `supply_native_scrubbed` → derived via `circulating_residual('supply_native')` macro.
- `supply_native_raw` → renamed to `total_supply_native`.
- `holder_count_scrubbed` → derived via `circulating_residual('holders')` macro.
- `holder_count_raw` → renamed to `total_holders`.
- `holder_count_dust_filtered` → **dropped entirely; no replacement**. The `$0.005` dust threshold was abandoned per #4988 as an arbitrary legacy-imitation. Any FE display reading this column must either drop the surface or switch to a different filter the design ratifies.

For each surface, decide: read from the SSOT (`agg_comparison_chain_contract_date.nextgen_scrubbed_value` / `nextgen_raw_value` / `external_value`) OR derive client-side using the `circulating_residual` formula `total - bridged - treasury - premint - peg_stability - wrap_mint`. The SSOT path is the canonical one — derivation lives in dbt, FE just reads the result.

**Source of truth for the formula:** [`nextgen_dbt/macros/comparison/circulating_residual.sql`](../../../macros/comparison/circulating_residual.sql). Any FE-side client-side derivation MUST reference the macro by file path, not paste the formula inline — the macro file is the canonical statement and is durable across cube rename cycles.

**Role shape hint:** comparison-tables/data-shape implementation lead for the column-read inventory; UX/design lead for the per-surface "read SSOT vs derive" call where the surface logic interacts with display intent.

**Dependencies on dbt-side:** none. Supply cube shape on `main` is post-#4988.

**Acceptance criteria:**
- Zero references in FE source to `supply_usd_scrubbed`, `supply_usd_raw`, `supply_native_scrubbed`, `supply_native_raw`, `holder_count_scrubbed`, `holder_count_raw`, `holder_count_dust_filtered` as Snowflake column names.
- Each FE display surface that previously read those columns has a decision recorded (read SSOT vs derive client-side) + the chosen path implemented.
- Any FE surface that depended on `holder_count_dust_filtered` is explicitly removed OR has a ratified replacement filter.

### §B1.H3 — `token_asset_class` filter reads on token-grain cubes (high-impact)

**Deliverable:** sweep FE reader code for `WHERE token_asset_class = '<value>'` predicates against the 7 token-grain cubes (`agg_daily_evm_transfer_metrics_chain_contract`, `_chain_contract_transfer_type`, `_chain_contract_address_transfer_type`, `_symbol`, `_symbol_transfer_type`, `_chain_protocol_transfer_type`, `_chain_protocol`). The `token_asset_class` column was DROPPED from output grain on these cubes in #5066 — its universe-filter role moved to the source-CTE level via the `legacy_all_filter` macro. Any FE code filtering on `token_asset_class` against these cubes will get a `column not found` error.

For each FE site:
- If the intent is "stablecoin-only" filtering: remove the predicate. The cubes already emit stablecoin-scoped rows (universe filter applied upstream).
- If the intent is "discriminate by asset_class for multi-asset display": join `gold_protocol_contracts` for the asset_class, OR migrate the read to a chain-grain cube (where `token_asset_class` is RETAINED as a grain partition).

Note: chain-grain cubes (`agg_daily_evm_transfer_metrics_chain_asset_class`, `_chain_asset_class_transfer_type`, `agg_daily_evm_supply_metrics_chain_asset_class`, `agg_daily_evm_fees_metrics_chain_asset_class`) KEEP `token_asset_class` in grain. Filters on those cubes are unchanged.

**Role shape hint:** Snowflake schema reviewer — same discovery channel as §B1.H1.

**Dependencies on dbt-side:** none.

**Acceptance criteria:**
- Zero `WHERE token_asset_class = ...` predicates in FE source against any of the 7 token-grain cubes.
- Filters against the 4 chain-grain cubes remain (those are correct).
- Any "discriminate by asset_class" intent on token-grain reads has a documented migration path (join dim, switch grain, etc.).

### §B2.M2 — Standalone comparison views — direct reads (medium-impact)

**Deliverable:** for any standalone comparison view (the existing `_chain_transfer_type` × 3, `_by_entity` × 3, `_fees`) the FE consumes, document the direct-read path. Standalone views don't appear in the WIDE SSOT — they're queried directly.

The list of standalone views + their grain is at [dbt#5123 §2.2](../nextgen_architecture/quality_hub_data_structure.md#22--current-standalone-view-inventory-by-grain).

**Note:** the 3 new Phase-5 entity-family cubes (`daily_transfer_metrics_chain_protocol`, `_protocol`, `_protocol_transfer_type`) + their 9 standalone comparison views (`vw_comparison_stablecoin_{transfer_volume,transfer_count,dau}_chain_protocol` / `_protocol` / `_protocol_transfer_type`) ship to prod for analyst SQL-direct querying. They are NOT in the FE-consumption inventory per the no-new-viz reframe; analysts query them directly via Snowflake.

**Role shape hint:** frontend implementation lead maintains the direct-read inventory; pairs with §B1.H1 projection map.

**Dependencies on dbt-side:** none.

**Acceptance criteria:**
- FE inventory of standalone-view reads is complete; no FE site reads a view that doesn't appear in the inventory.
- Each direct-read site has its grain key documented (e.g. `vw_comparison_stablecoin_dau_by_entity` reads at `(block_date, chain, artemis_protocol_id)`).

### §C — BI / dashboard / saved-query audit (low-impact, cross-cutting)

**Deliverable:** audit BI dashboards (Looker / Tableau / Hex), saved Snowflake queries, and any operator notebooks for hardcoded references to the 11 pre-#5066 cube aliases + the dropped supply columns from §B1.H2. Update or retire each.

**Role shape hint:** §C audit ownership is OUTSIDE both fleets' surfaces — BI dashboards (Looker / Tableau / Hex), saved Snowflake queries, and operator notebooks are owned by their respective stakeholders, not by either fleet. The frontend-fleet lead surfaces the inventory ask to the BI stakeholder community; a non-fleet coordinator (BI ops lead, or a distributed "audit-your-own-dashboards" model) owns execution. Neither data-fleet nor frontend-fleet is on the hook to do this audit themselves — surfacing the ask is the routing contract.

**Dependencies on dbt-side:** none.

**Acceptance criteria:**
- Inventory of BI surfaces touching the renamed cubes / dropped columns.
- Each surface has a status: updated, retired, or out-of-scope (e.g., personal scratch queries that the owner accepts will break).

---

## Stream 2 — Retire / pipeline coordination sequencing

### The two-phase contract

The safe sequence for removing an upstream model that an FE consumer reads from:

1. **Phase A — FE retire**: FE PR lands removing the consumer-side read of the deprecated table/column. FE deployment rolls out to prod.
2. **Confirmation window**: 7-day observation window. Snowflake `QUERY_HISTORY` confirms zero reads of the deprecated table from any FE service account across the window.
3. **Phase B — data-fleet asset removal**: dbt PR lands removing the upstream model. The model's Snowflake table is dropped on the next prod run.

Steps 1 → 2 → 3 are strictly sequential. Skipping step 2 risks FE breakage if a FE worker re-introduces the old read between PR merge and prod deploy, OR if a cached BI dashboard / saved query reads the deprecated surface during the window.

### Phase A reversibility

Phase A is reversible by design: the deprecated upstream table remains backed by data throughout the 7-day window. If the FE retire deploy regresses a display surface, the frontend-fleet can re-add the deprecated read; data is still flowing. Phase B is the irreversible step — it drops the upstream model, after which any straggler reader breaks hard.

### Specific tickets

- **artemis-quality-hub#704** — FE-side retire ticket (Phase A)
- **dbt#5127** — data-fleet asset removal ticket (Phase B)

### Signal-back contract

When Phase A is complete + the 7-day window passes, the frontend-fleet signals the data-fleet with:
1. PR link for the merged artemis-quality-hub#704 retire
2. Date the FE deployment rolled to prod
3. Snowflake `QUERY_HISTORY` query proving zero reads in the trailing 7 days from any FE service account on the deprecated table

On receipt of that signal-back, the data-fleet fires dbt#5127 (or its successor) as the asset-removal PR.

**Signal channel:** post the 3-item signal-back as a comment on the data-fleet asset-removal PR itself (dbt#5127 or its successor). PR-comment threads are auditable, durably linked, and put the signal next to the action it gates.

### QUERY_HISTORY check — canonical query template

Run in Snowflake against `SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY`:

```sql
SELECT query_text, user_name, role_name, start_time
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE start_time >= DATEADD(day, -7, CURRENT_TIMESTAMP())
  AND user_name IN (<FE service-account user list — frontend-fleet confirms>)
  AND query_text ILIKE '%<deprecated_table_name>%'
ORDER BY start_time DESC;
```

Empty result = clean. Non-empty = the table is still being read; do NOT proceed to Phase B.

Ownership: data-fleet runs the query as the final pre-Phase-B gate; frontend-fleet provides the service-account user list as part of the signal-back artifact.

### Edge case: BI / dashboard / saved-query consumers

§C surfaces consumers outside the FE service-account read surface. If any BI / Hex / Tableau dashboard reads the deprecated table, `QUERY_HISTORY` will show non-zero reads under the BI user, NOT the FE service account. The signal-back must also verify BI consumers are clear, OR explicitly accept the BI breakage as out-of-scope.

Recommend: §C audit lands first (Stream 1 prerequisite), then Phase A, then the 7-day window, then Phase B. Strict ordering.

---

## Stream 3 — LONG-asset emission alignment (dbt-internal, not on cross-fleet path)

The LONG-asset cube reshape (per-grain SSOT + per-source-as-discriminator instead of pivot column-suffix) is dbt-internal architecture work. Co-existence is the locked architectural shape: LONG and WIDE serve distinct surfaces (chart-feed vs verdict/KPI). Frontend reads WIDE (`agg_comparison_chain_contract_date.nextgen_scrubbed_value` / `_raw_value` / `external_value`) for the existing display — no projection-map updates required.

The per-component metric-vocab extension (per [dbt#5123 §10.1](../nextgen_architecture/quality_hub_data_structure.md#101--12-extension-ratified-long-asset-emission-shape) — `stablecoin_supply_circulating`, `_bridged`, `_treasury`, `_premint`, `_peg_stability`, `_wrap_mint`, plus the parallel `_native` set and the `stablecoin_tokenholder_count_*` set) still ships under reduced scope: per-grain SSOT alignment + analyst SQL access to per-component values via the LONG cube. No FE display consumes the per-component values post-§B3.M3 drop; the metric-vocab inventory is no longer a cross-fleet ratify (no projection-map names to coordinate).

---

## Summary of asks for the frontend-fleet

| # | Ask | Owner suggestion | Output |
|---|---|---|---|
| 1 | Route Stream 1 sub-items (§B1.H1, H2, H3 + §B2.M2) per the shape hints; spawn FE-side tickets in artemis-quality-hub | frontend-fleet lead | per-sub-item tickets + acceptance-criteria contract |
| 2 | Ratify the Stream 2 signal-back contract (PR + deployment date + QUERY_HISTORY proof; 7-day window; signal-back posted as a comment on dbt#5127 or its successor) | frontend-fleet lead + product lead | a one-screen doc that lives alongside artemis-quality-hub#704 |
| 3 | Surface the §C BI / dashboard / saved-query audit ask to the BI stakeholder community; identify a non-fleet coordinator (or distributed "audit-your-own-dashboards" model) | frontend-fleet lead | §C audit inventory owned outside both fleets |

---

## Notes on discipline

- All cross-references use PR # / file path / concept anchor — no calendar dates, no event refs (per `feedback_convention_over_event` durability discipline).
- Recommendations on role routing are SUGGESTIONS based on the lens-area mappings in the dbt#5121 §7 + dbt#5123 §10 enrichments. The frontend-fleet lead routes per actual fleet strengths.
- This doc lives as a companion to [qh_post_5066_rework.md](qh_post_5066_rework.md) — the gap-report doc covers the dbt-side surface; this doc covers the cross-fleet routing surface.
