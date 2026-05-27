# Metrics Flavors — `_observed` + `_filtered` (Canonical Reference)

**Status:** ratified canonical design. Self-contained — all decisions explained inline; no external planning doc references.
**Supersedes:** the historical `_all` / `_p2p` / `_artemis` flavor convention for nextgen consumption.
**Scope:** all nextgen **transfer-side** metrics + the QH migration-validation surface. **Supply-side cubes use a different shape (component-enumeration)** — see [Supply-side departure](#supply-side-departure-post-4988) below for the inheritance boundary.

## Supply-side departure (post-#4988)

The `_observed` + `_filtered` flavor pair documented here applies to **transfer-side cubes only** (`agg_daily_evm_transfer_metrics_*`, all 11 of them). The supply-side cubes (`agg_daily_evm_supply_metrics_chain_contract` + `agg_daily_evm_supply_metrics_chain_asset_class`) departed from this design in PR #4988 + adopted a **component-enumeration shape**: `total_*` columns + 5 locked component triples (`bridged_*`, `treasury_*`, `premint_*`, `peg_stability_*`, `wrap_mint_*`) × `{supply_usd, supply_native, holders}`. Circulating supply is DERIVED at the comparison-view layer via the [`circulating_residual` macro](../../macros/comparison/circulating_residual.sql) as `total - sum(components)` — there is no `supply_usd_scrubbed` column on the production cubes anymore. See [`../nextgen_architecture/quality_hub_data_structure.md`](../nextgen_architecture/quality_hub_data_structure.md) §3 for the canonical supply architecture.

The fees cube (`agg_daily_evm_fees_metrics_chain_asset_class`) is single-family (no `_observed`/`_filtered`) per Bolton I6 — fees are gas-token denominated, not subject to the legacy methodology mirror.

## TL;DR

Nextgen ships **two flavors** of every transfer metric:

| Flavor | What it is | Use case |
|---|---|---|
| **`_observed`** | Truly raw — no filters, every labeled transfer counted | The honest-flow metric; consumer-facing analytics that need to see everything |
| **`_filtered`** | Legacy `_all` methodology recreation: NULL/zero filter (`coalesce(amount_usd, amount_native) > 0`) + COALESCE-to-1 for missing prices, applied through `legacy_all_filter()`. Self-transfer / intra-CEX exclusion are achieved upstream via the labeled-view `is_*_circulating` flags (Phase 3 Option B), not as separate cube-level filters. | Migration-validation parity with legacy `_all`; consumer-facing default "reasonable" semantic |

**Architecturally:** the two flavors live as **paired columns in a single materialized cube** (single-cube architecture, ratified). Separate `parity_*` cube materialization has been retired. See [`observed.md`](observed.md) + [`filtered.md`](filtered.md) for precise definitions; their canonical suffixes are `_observed` and `_filtered`.

**Implementation status (2026-05-20):** wide-cube refactor has landed — production cubes (`agg_daily_evm_token_transfer_metrics`, `agg_daily_evm_token_supply`, `agg_daily_evm_token_supply_chain`, `agg_daily_evm_token_metrics_chain`, weekly + monthly rollups) emit paired `_observed` + `_filtered` columns directly. `parity_*.sql` source files have been removed. EOA-join cleanup from supply cubes shipped via PR #4736. Cleanup still pending on `main`: `vw_evm_p2p_transfer_metrics.sql`, `macros/comparison/legacy_p2p_filter.sql`, the `p2p`/`artemis` branches inside `compare_stablecoin_volume_for_branch.sql`, and the `p2p_stablecoin_*`/`artemis_stablecoin_*` rows in `metric_catalog_seed.csv` are still in repo as transitional surfaces.

## What this replaces

Legacy had three flavor facts per chain: `fact_<chain>_stablecoin_metrics_all`, `_p2p`, `_artemis`. In nextgen:

- `_observed` is a **new shape** with no legacy counterpart (no legacy fact applied zero filters).
- `_filtered` is the **direct nextgen equivalent of legacy `_all`** — same filter set, expected within tolerance.
- `_p2p` is **SUNSET ENTIRELY in nextgen consumption**. Legacy fact retained on disk for historical reference; metric-tier consumers (vw_comparison_*_p2p, vw_evm_p2p_transfer_metrics, p2p catalog entries) are slated for cleanup as part of the migration.
- `_artemis` is **SUNSET ENTIRELY in nextgen consumption**. Legacy `_artemis`'s distinguishing methodology — MEV exclusion, Ethena `contract_to_contract` removal, broader intra-CEX/MM same-sub-category exclusion — is **NOT inherited into `_filtered`**. `_filtered` mirrors legacy `_all`'s thin filter set (NULL/zero + COALESCE-to-1) only. Self-transfer / intra-CEX semantics enter through the upstream labeled-view `is_*_circulating` flags (Phase 3 Option B), not as cube-level filters. Legacy `_artemis` fact retained on disk for historical reference.

See [`migration_from_legacy.md`](migration_from_legacy.md) for the migration sequencing + per-PR breakdown.

## QH migration-validation surface

Quality Hub diffs **two axes post-cutover:** `status_legacy_vs_scrubbed` (legacy `_all` ↔ nextgen `_filtered`) and `status_legacy_vs_raw` (legacy `_all` ↔ nextgen `_observed`), plus `status_scrubbed_vs_raw` for internal consistency. The rename from the historical `status_lg_parity` shipped via PR #4827; further rename to the full-word `vs` pattern shipped via PR #4830 (see [`../decisions/2026-05-19-qh-vocabulary-full-word-vs-pattern.md`](../decisions/2026-05-19-qh-vocabulary-full-word-vs-pattern.md)).

Reason: `_filtered` is the explicit semantic recreation of legacy `_all`. Empirically validated against USDe ETH 2026-05-16 (parity cube $409.6M ≈ legacy `_all` $409.8M, ~0.05% diff). `_observed` is the no-filter cut — diff against legacy `_all` measures the cumulative effect of the legacy filters as data, not as a regression.

## Why this design

The legacy three-flavor convention embedded multiple opinions in the cube layer:
- `_all` = legacy-default filter set (NULL/zero + COALESCE-to-1, plus upstream `fact_<chain>_stablecoin_transfers` filters)
- `_p2p` = transfer-type subset (wallet-to-wallet + cex_deposit/withdrawal minus intra-CEX)
- `_artemis` = `_all` + additional MEV-style removals (Ethena `contract_to_contract`, broader intra-CEX/MM same-sub-category)

This required three cubes per chain × per metric. Consumers had to know which flavor to query. In QH, three parity axes (`status_lg_*`) had to be tracked.

The ratified design collapses this to:
- **One materialized cube per metric grain.**
- **Two paired columns per measure (`_observed` + `_filtered`).** Both emitted in a single SELECT-GROUP-BY pass over the labeled view via paired CASE-WHEN aggregations.
- **Parity cube materialization retired.** The legacy-`_all` recreation lives as the `_filtered` column inside the production cube.
- **`_p2p` and `_artemis` BOTH sunset from production / QH surfaces.** Neither flavor's distinguishing methodology is inherited anywhere in nextgen. Legacy facts are retained on disk for historical reference only, and transitional consumers are slated for cleanup (see `migration_from_legacy.md` for what's still extant in repo).

Net outcome: ~50% reduction in cube materialization compute (parity cube eliminated), single migration-validation axis in QH, simpler consumer mental model.

## Empirical evidence underpinning the ratify

USDe (`0x4c9edd5852cd905f086c759e8383e09bff1e68b3`) on Ethereum 2026-05-16:

| Source | Volume native | Note |
|---|---:|---|
| `fact_ethereum_stablecoin_metrics_all` (legacy `_all`) | 409,803,950 | Baseline — `_filtered` mirrors this |
| `agg_daily_evm_token_transfer_metrics.transfer_volume_native_filtered` (production `_filtered` column, validated via parity cube proxy at the time of ratify) | 409,605,435 | ~0.05% off legacy — successful recreation |
| `fact_ethereum_stablecoin_metrics_artemis` (legacy `_artemis`) | 294,510,385 | -28% smaller than `_all`. **NOT inherited into `_filtered`** — the `_artemis` methodology (Ethena c2c removed + broader intra-CEX/MM) is sunset entirely |
| `fact_ethereum_stablecoin_metrics_p2p` (legacy `_p2p`) | 16,609,245 | Transfer-type subset — sunset entirely |
| `agg_daily_evm_token_transfer_metrics.transfer_volume_native_observed` (production `_observed` column) | 578,948,233 | +41% larger than `_all` (no filters at all; validates `_observed` is a distinct product) |

USDT ETH 2026-05-16: legacy `_all` $7.81B; nextgen production $8.03B (+2.78%) — smaller delta because USDT is p2p-dominant, less c2c flow than USDe.

## Files in this directory

| File | Purpose |
|---|---|
| [`README.md`](README.md) | This overview |
| [`observed.md`](observed.md) | `_observed` flavor definition + use cases |
| [`filtered.md`](filtered.md) | `_filtered` flavor definition + filter set + use cases |
| [`migration_from_legacy.md`](migration_from_legacy.md) | What changes, what stays, sequencing + per-PR breakdown |
| [`decisions_log.md`](decisions_log.md) | Chronological canonical decision log with PR refs |

## In-repo cross-references

- [`../INDEX.md`](../INDEX.md) — engineering team nav-pointer for the broader `metrics/` directory
- [`../sunset_decisions_log.md`](../sunset_decisions_log.md) — historical sunset decisions log (this PR's `decisions_log.md` is the canonical replacement)
- [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) — empirical inventory of `_p2p`/`_artemis` consumption in nextgen + QH
- [`../wallet_label_utilization_audit.md`](../wallet_label_utilization_audit.md) — deeper audit of the 8 wallet-dependent `labeled_transfer_type` values
- [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" — canonical eoa-join verdict (PR #4736)
- [`../legacy_methodology/`](../legacy_methodology/) — historical SQL archaeology for legacy filter sets (retained as reference for `_filtered` spec)

## Relevant PRs

- **#4724** — D1 dispatch (ETH parity rollout sequencing)
- **#4727** — Bootstrap (legacy dim → nextgen seed migration)
- **#4731** — `trace-contract-pair-upstream` methodology skill (analyst dispatch)
- **#4733** — ratified flavor design docs (this `flavors/` directory)
- **#4734** — A1 spine bug fix (Peter): `ROW_NUMBER` partition by chain corrected; supply rows expand 34x post-merge
- **#4735** — drift-fix (banners + INDEX + inventory + sunset_decisions_log)
- **#4736** — EOA partial drop: supply-cube joins drop (`p2p_supply_*` were `_p2p` flavor mirrors); labeled-view joins stay (load-bearing for `labeled_transfer_type`)
- **#4737** — closed (no surviving artifact)
