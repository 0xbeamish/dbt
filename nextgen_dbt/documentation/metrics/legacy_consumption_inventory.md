# Legacy `_p2p` / `_artemis` Consumption Inventory

**Date:** 2026-05-18
**Purpose:** empirical inventory of where `_p2p` and `_artemis` semantics are currently consumed in nextgen + QH paths. Supports the unwind sequencing in [`flavors/migration_from_legacy.md`](flavors/migration_from_legacy.md).
**Source:** grep against `nextgen_dbt/models/metrics/` + `nextgen_dbt/models/quality_hub/` + `nextgen_dbt/macros/tests/` per dispatch ask.

---

## Inventory 1 — Do nextgen cubes produce `_p2p` or `_artemis` variants?

**Verdict:** NO separate materialized cubes for `_p2p` / `_artemis`. The production cube is branch-agnostic (preserves all `labeled_transfer_type` values in grain); branch-specific outputs are TEST-tier only.

| Surface | Reference | Status |
|---|---|---|
| Separate materialized cubes for `_p2p` | None | ✓ no cubes |
| Separate materialized cubes for `_artemis` | None | ✓ no cubes |
| Production cube (`agg_daily_token_transfer_metrics`) | preserves all `labeled_transfer_type` values in grain | ✓ branch-agnostic |
| Parity cube (`parity_agg_daily_token_transfer_metrics`) | preserves all `labeled_transfer_type` values; applies legacy `_all` arm methodology (= functionally `_scrubbed`-recreation per the ratified design) | ✓ functionally legacy-`_all` arm recreation |
| Test-tier branch dispatch | `nextgen_dbt/macros/tests/compare_stablecoin_volume_for_branch.sql` (lines 76-97 + 170-176) — dispatches on `branch='all'|'p2p'|'artemis'` | exists |
| Per-chain test files | `nextgen_dbt/tests/metrics/compare_<chain>_stablecoin_volume.sql` × 27 chains; each invokes macro 3 times | exists |
| Metric catalog entries | `nextgen_dbt/models/metrics/seeds/metric_catalog_seed.csv` — 12 `p2p_stablecoin_*` + 3 `artemis_stablecoin_*` metric definitions | exists (catalog only — routes p2p to production cube via filter; routes artemis to labeled view directly) |
| Documentation | `nextgen_dbt/models/metrics/evm/cubes/__stablecoin_metric_branches.md` (lines 17-35) — defines semantic branches | exists |

## Inventory 2 — Does quality_hub query legacy `_p2p` / `_artemis`?

**Verdict:** YES for `_p2p` (legacy fact `_p2p` referenced in 2 QH comparison views + 1 migration-validation view). NO direct queries for `_artemis` legacy fact — artemis branch in compare-macro reads from `fact_*_metrics_all` (not `_artemis`) per a 2026-04-30 redirect.

| Surface | Reference | Reads `_p2p`? | Reads `_artemis`? |
|---|---|---|---|
| `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_p2p.sql` line 46 | three-way legacy/parity/nextgen for p2p metric | YES (`LEGACY_PROD.fact_ethereum_stablecoin_metrics_p2p`) | no |
| `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_all.sql` line 50 | three-way for all metric | no | no |
| `nextgen_dbt/models/quality_hub/migration_validation/vw_migration_validation_three_way_token_transfer.sql` lines 41 + 101 | drilldown for transfer + DAU | YES (`fact_*_metrics_p2p` line 101) | no |
| `nextgen_dbt/macros/tests/compare_stablecoin_volume_for_branch.sql` lines 186-204 | branch dispatch: 'all'→`_all`, 'p2p'→`_p2p`, 'artemis'→`_all` (per the 2026-04-30 redirect) | YES (line 202-204) | NO (artemis branch routes to `_all`) |
| Per-chain test files (27 files) | each calls macro 3 times | YES (via macro p2p branch) | NO (artemis branch routes to `_all`) |

**Empirical QH cube metric distinct values today** (queried directly):
- `AGG_COMPARISON_CHAIN_CONTRACT_DATE`: 6 metrics — `stablecoin_dau`, `stablecoin_supply`, `stablecoin_tokenholder_count`, `stablecoin_transfer_count`, `stablecoin_transfer_volume_all`, `stablecoin_transfer_volume_p2p`. **No `_artemis` metric.**
- `AGG_COMPARISON_CHAIN_DATE`: same 6 metrics.
- `AGG_QUALITY_HUB_SUMMARY` signal_keys: 7 — `migration_validation.{watermarks, null_rates, coverage_gap, a_c_agreement, actual_legacy_vs_parity_drift, threshold_breach_summary}` + `external_pegs.stablecoin_supply`. **No direct `_p2p` or `_artemis` reference.**

## Unwind difficulty estimate

For removing `_p2p` and `_artemis` from QH + nextgen consumption:

| Task | File count | PR count | Risk |
|---|---|---|---|
| Remove `_p2p` branch from compare-macro + per-chain tests | 1 macro + 27 test files | 1 PR | LOW |
| Remove `_artemis` branch from compare-macro + per-chain tests | 1 macro + 27 test files (same PR as above) | included | LOW |
| Drop `vw_comparison_stablecoin_transfer_volume_p2p.sql` | 1 file delete | 1 PR | LOW |
| Refactor `vw_migration_validation_three_way_token_transfer.sql` to drop p2p CTE | 1 file refactor | included | LOW |
| Drop `LEGACY_PROD.fact_*_metrics_p2p` source references in `legacy_sources.yml` (24 chains) | 1 file refactor | included | LOW |
| Re-point `stablecoin_metrics_automatic_labels` macro to drop `_p2p` + `_artemis` from per-chain `ez_*` models (26 chains) | 1 macro refactor — cascades through 26 production models | 1 PR (with per-chain validation pass) | MEDIUM (touches production consumer surface) |
| Update QH wide-form materializer to stop emitting `stablecoin_transfer_volume_p2p` metric rows | Unknown location — see `flavors/migration_from_legacy.md` §"Surprising gap" — wide-form cube source not in this dbt repo | 1 PR (after locator dispatch) | MEDIUM |
| Documentation cleanup (per-metric defs + gaps refs) | ~5 doc files | 1 PR | LOW |

**Totals:**
- **DELETE:** 2 files (`vw_comparison_stablecoin_transfer_volume_p2p.sql` + 24 entries in `legacy_sources.yml` for `_p2p` facts — `_artemis` legacy facts never registered as sources)
- **REFACTOR:** 5 model/macro files + 27 test files + ~5 doc files
- **Total PR count estimate:** 4 PRs across 2-3 weeks
- **Risk overall:** LOW for QH-scope cleanup; MEDIUM for the 26 `ez_*` model cascade (requires per-chain validation) and the QH wide-form materializer (location TBD)
- **Sequencing dependency:** must complete the QH wide-form materializer locator FIRST (per `flavors/migration_from_legacy.md` §"Surprising gap"), THEN proceed with the 4-PR sequence

## Recommended sequencing

1. **Dispatch:** locate the QH wide-form `AGG_COMPARISON_CHAIN_CONTRACT_DATE` materializer (closed_source/, iceberg/, Dagster asset, or Heroku app — currently unknown). Owner: Lumbergh → Peter or Bolton.
2. **PR 1:** drop `_p2p` + `_artemis` branches from compare-macro + per-chain test files (test-tier; zero production impact).
3. **PR 2:** drop `vw_comparison_stablecoin_transfer_volume_p2p.sql` + refactor `vw_migration_validation_three_way_token_transfer.sql` + drop `_p2p` legacy source entries.
4. **PR 3:** re-point `stablecoin_metrics_automatic_labels` macro to drop `_p2p` + `_artemis` references; cascades through 26 `ez_*` models. Per-chain validation pass required.
5. **PR 4:** update QH wide-form materializer to stop emitting `stablecoin_transfer_volume_p2p` rows. Coordinate with Erlich frontend rescope.

See `flavors/migration_from_legacy.md` for the broader migration sequencing (this inventory is the `_p2p` / `_artemis` retirement subset of that plan).

## eoa_addresses assessment (per ratified design correction)

Empirical grep + classification of `eoa_addresses` usage in nextgen — final verdict per PR #4736: **PARTIAL DROP.** Two supply-cube joins DROP (`p2p_supply_*` were `_p2p` flavor mirrors); 4 labeled-view joins STAY (load-bearing for `labeled_transfer_type` classification consumed by ~100 downstream files).

**`_scrubbed` does NOT require `is_wallet`** — verified empirically via `classify_labeled_transfer_type` macro trace at `nextgen_dbt/macros/evm/classify_labeled_transfer_type.sql:54-87`. The legacy `_all` arm filter set uses `from_address != to_address`, sub-category/application ID matching, and amount/NULL checks; none reference EOA distinction.

Full canonical verdict: see [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) §"eoa_addresses assessment" (PR #4736).
Wallet label utilization audit (Option C ratify): see [`wallet_label_utilization_audit.md`](wallet_label_utilization_audit.md).
