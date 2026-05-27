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
| Production cube (`agg_daily_evm_token_transfer_metrics`) | paired `_observed` + `_filtered` columns; preserves all `labeled_transfer_type` values in grain | ✓ branch-agnostic |
| Parity cube source files | RETIRED — `_scrubbed` lives as a column on the production cubes | ✓ retired |
| Test-tier branch dispatch | `nextgen_dbt/macros/comparison/compare_stablecoin_volume_for_branch.sql` — dispatches on `branch='all'|'p2p'|'artemis'` (still extant; slated for `p2p`/`artemis` branch removal in Option C cleanup) | exists |
| Per-chain test files | `nextgen_dbt/tests/metrics/compare_<chain>_stablecoin_volume.sql`; each currently invokes the macro per branch | exists |
| Metric catalog entries | `nextgen_dbt/models/metrics/seeds/metric_catalog_seed.csv` — **6 `p2p_stablecoin_*` + 4 `artemis_stablecoin_*`** metric definitions still present (Option C cleanup pending) | exists |
| Documentation | `nextgen_dbt/models/metrics/evm/cubes/__stablecoin_metric_branches.md` — defines semantic branches | exists |

## Inventory 2 — Does quality_hub query legacy `_p2p` / `_artemis`?

**Verdict (updated 2026-05-20):** `_p2p` consumption has partially shed during cleanup. `_artemis` was never directly queried by QH (artemis branch in compare-macro reads from `fact_*_metrics_all` per a 2026-04-30 redirect).

| Surface | Reference | Reads `_p2p`? | Reads `_artemis`? |
|---|---|---|---|
| `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_p2p.sql` | three-way legacy/parity/nextgen for p2p metric | DELETED (no longer in repo) | n/a |
| `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_all.sql` | three-way for all metric | no | no |
| `nextgen_dbt/models/quality_hub/migration_validation/vw_migration_validation_three_way_token_transfer.sql` | drilldown for transfer + DAU | DELETED (no longer in repo; the migration_validation directory now contains `audit_findings`, `coverage_shape`, `legacy_vs_raw_agreement`, `null_rates`, and `watermarks` views only) | n/a |
| `nextgen_dbt/macros/comparison/compare_stablecoin_volume_for_branch.sql` | branch dispatch: 'all'→`_all`, 'p2p'→`_p2p`, 'artemis'→`_all` (per the 2026-04-30 redirect) | YES — still extant pending Option C cleanup | NO (artemis branch routes to `_all`) |
| Per-chain test files | each calls macro per branch | YES (via macro p2p branch) — pending Option C cleanup | NO (artemis branch routes to `_all`) |

**Empirical QH cube metric distinct values today** (queried directly):
- `AGG_COMPARISON_CHAIN_CONTRACT_DATE`: 6 metrics — `stablecoin_dau`, `stablecoin_supply`, `stablecoin_tokenholder_count`, `stablecoin_transfer_count`, `stablecoin_transfer_volume_all`, `stablecoin_transfer_volume_p2p`. **No `_artemis` metric.**
- `AGG_COMPARISON_CHAIN_DATE`: same 6 metrics.
- `AGG_QUALITY_HUB_SUMMARY` signal_keys: 7 — `migration_validation.{watermarks, null_rates, coverage_gap, a_c_agreement, actual_legacy_vs_parity_drift, threshold_breach_summary}` + `external_pegs.stablecoin_supply`. **No direct `_p2p` or `_artemis` reference.**

## Unwind difficulty estimate

For removing `_p2p` and `_artemis` from QH + nextgen consumption:

Status as of 2026-05-20:

| Task | Status |
|---|---|
| Drop `vw_comparison_stablecoin_transfer_volume_p2p.sql` | ✅ DONE — file no longer in repo |
| Refactor `vw_migration_validation_three_way_token_transfer.sql` (drop the p2p CTE) | ✅ DONE — view no longer in repo; replaced by `audit_findings`, `coverage_shape`, `legacy_vs_raw_agreement`, `null_rates`, `watermarks` views |
| Drop `p2p_supply_*` + `eoa_addresses` join from supply cubes | ✅ DONE (PR #4736) |
| Wide-cube refactor (paired `_observed` + `_filtered` columns) | ✅ DONE — production cubes ship paired columns; parity cube source files retired |
| QH vocabulary rename to `status_legacy_vs_*` | ✅ DONE (PRs #4827 + #4830) |
| Remove `_p2p` branch from `macros/comparison/compare_stablecoin_volume_for_branch.sql` + per-chain tests | 📋 PENDING |
| Remove `_artemis` branch from same macro + per-chain tests | 📋 PENDING |
| Delete `vw_evm_p2p_transfer_metrics.sql` + `legacy_p2p_filter.sql` | 📋 PENDING |
| Remove 6 `p2p_stablecoin_*` + 4 `artemis_stablecoin_*` rows from `metric_catalog_seed.csv` | 📋 PENDING |
| Drop `LEGACY_PROD.fact_*_metrics_p2p` source references in `legacy_sources.yml` | 📋 PENDING |
| Re-point `stablecoin_metrics_automatic_labels` macro consumers to read nextgen cubes instead of legacy facts | 📋 PENDING (per-chain Path A regen sequencing — see `decisions/2026-05-19-path-a-regen-sequencing.md`) |

**Risk:** LOW for the remaining Option C macro/seed cleanup. MEDIUM for the per-chain `ez_*` cascade once the cutover begins (requires per-chain validation pass).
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

Wallet label utilization audit (Option C ratify): see [`wallet_label_utilization_audit.md`](wallet_label_utilization_audit.md).
