# Metrics Flavors — `_raw` + `_scrubbed` (Canonical Reference)

**Status:** ratified canonical design as of 2026-05-18. Self-contained per Chris tg 4625 durable-source-of-truth rule — all decisions explained inline; no external planning doc references.
**Supersedes:** the historical `_all` / `_p2p` / `_artemis` flavor convention for nextgen consumption.
**Scope:** all nextgen stablecoin transfer metrics + the QH migration-validation surface.

## TL;DR

Nextgen ships **two flavors** of every transfer metric:

| Flavor | What it is | Use case |
|---|---|---|
| **`_raw`** | Truly raw — no filters, every labeled transfer counted | The honest-flow metric; consumer-facing analytics that need to see everything |
| **`_scrubbed`** | Legacy `_all` methodology recreation: NULL/zero filter + self-transfer exclusion + intra-CEX tx-level same-app exclusion + COALESCE-to-1 for missing prices | Migration-validation parity with legacy `_all`; consumer-facing default "reasonable" semantic |

**Architecturally:** the two flavors live as **paired columns in a single materialized cube** (single-cube architecture per Chris tg 4564 + tg 4569 ratify). Separate `parity_*` cube materialization is being retired. See [`raw.md`](raw.md) + [`scrubbed.md`](scrubbed.md) for precise definitions.

**Implementation status:** this is the target flavor design. While rollout is in progress, `main` can still contain transitional parity cubes, `_p2p` / `_artemis` catalog entries, and QH comparison views. Those surfaces are migration scaffolding, not active product direction.

## What this replaces

Legacy had three flavor facts per chain: `fact_<chain>_stablecoin_metrics_all`, `_p2p`, `_artemis`. In nextgen:

- `_raw` is a **new shape** with no legacy counterpart (no legacy fact applied zero filters).
- `_scrubbed` is the **direct nextgen equivalent of legacy `_all`** — same filter set, expected within tolerance.
- `_p2p` is **SUNSET ENTIRELY in nextgen consumption** (Chris tg 4543/4631). Legacy fact retained on disk for historical reference; metric-tier consumers (vw_comparison_*_p2p, vw_evm_p2p_transfer_metrics, p2p catalog entries) are slated for cleanup as part of the migration.
- `_artemis` is **SUNSET ENTIRELY in nextgen consumption** (Chris tg 4543/4569). Legacy `_artemis`'s distinguishing methodology — MEV exclusion, Ethena `contract_to_contract` removal, broader intra-CEX/MM same-sub-category exclusion — is **NOT inherited into `_scrubbed`**. Per Chris tg 4569 explicit ratify: `_scrubbed` is legacy `_all`'s filter set ONLY (NULL/zero + self-transfer + intra-CEX tx-level + COALESCE-to-1), "no more and no less." The intra-CEX tx-level filter that IS in `_scrubbed` comes from legacy `_all`'s basic filter set, NOT from `_artemis`'s broader scope. Legacy `_artemis` fact retained on disk for historical reference.

See [`migration_from_legacy.md`](migration_from_legacy.md) for the migration sequencing + per-PR breakdown.

## QH migration-validation surface

Quality Hub diffs **one axis post-cutover:** nextgen `_scrubbed` ↔ legacy `_all`. Column rename: `status_lg_parity` → `status_lg_scrubbed` (or just `status_lg`).

Reason: `_scrubbed` is the explicit semantic recreation of legacy `_all`. Empirically validated against USDe ETH 2026-05-16 (parity cube $409.6M ≈ legacy `_all` $409.8M, ~0.05% diff). If they agree at scale, migration is clean.

`_raw` does NOT have a QH parity counterpart — by design. `_raw` is a new product, not a legacy mirror.

## Why this design

The legacy three-flavor convention embedded multiple opinions in the cube layer:
- `_all` = legacy-default filter set (NULL/zero + self-transfer + intra-CEX tx-level + COALESCE-to-1)
- `_p2p` = transfer-type subset (wallet-to-wallet + cex_deposit/withdrawal minus intra-CEX)
- `_artemis` = `_all` + additional MEV-style removals (Ethena `contract_to_contract`, broader intra-CEX/MM same-sub-category)

This required three cubes per chain × per metric. Consumers had to know which flavor to query. In QH, three parity axes (`status_lg_*`) had to be tracked.

The ratified design collapses this to:
- **One materialized cube per metric grain.**
- **Two paired columns per measure (`_raw` + `_scrubbed`).** Both emitted in a single SELECT-GROUP-BY pass over the labeled view via paired CASE-WHEN aggregations.
- **Parity cube materialization retired.** The legacy-`_all` recreation lives as the `_scrubbed` column inside the production cube.
- **`_p2p` and `_artemis` BOTH sunset from production / QH surfaces.** Neither flavor's distinguishing methodology is inherited anywhere in nextgen. Legacy facts are retained on disk for historical reference only, and transitional consumers are removed through the migration cleanup.

Net outcome: ~50% reduction in cube materialization compute (parity cube eliminated), single migration-validation axis in QH, simpler consumer mental model.

## Empirical evidence underpinning the ratify

USDe (`0x4c9edd5852cd905f086c759e8383e09bff1e68b3`) on Ethereum 2026-05-16:

| Source | Volume native | Note |
|---|---:|---|
| `fact_ethereum_stablecoin_metrics_all` (legacy `_all`) | 409,803,950 | Baseline — `_scrubbed` mirrors this |
| `parity_agg_daily_token_transfer_metrics` (current parity cube ≈ future `_scrubbed` column) | 409,605,435 | ~0.05% off legacy — successful recreation |
| `fact_ethereum_stablecoin_metrics_artemis` (legacy `_artemis`) | 294,510,385 | -28% smaller than `_all`. **NOT inherited into `_scrubbed`** — the `_artemis` methodology (Ethena c2c removed + broader intra-CEX/MM) is sunset entirely |
| `fact_ethereum_stablecoin_metrics_p2p` (legacy `_p2p`) | 16,609,245 | Transfer-type subset — sunset entirely |
| `agg_daily_token_transfer_metrics` (current production cube ≈ future `_raw` column) | 578,948,233 | +41% larger than `_all` (no filters at all; validates `_raw` is a distinct product) |

USDT ETH 2026-05-16: legacy `_all` $7.81B; nextgen production $8.03B (+2.78%) — smaller delta because USDT is p2p-dominant, less c2c flow than USDe.

## Files in this directory

| File | Purpose |
|---|---|
| [`README.md`](README.md) | This overview |
| [`raw.md`](raw.md) | `_raw` flavor definition + use cases |
| [`scrubbed.md`](scrubbed.md) | `_scrubbed` flavor definition + filter set + use cases |
| [`migration_from_legacy.md`](migration_from_legacy.md) | What changes, what stays, sequencing + per-PR breakdown |
| [`decisions_log.md`](decisions_log.md) | Chronological canonical decision log with tg msg IDs + PR refs |

## In-repo cross-references (NO external planning docs per Chris tg 4625)

- [`../INDEX.md`](../INDEX.md) — engineering team nav-pointer for the broader `metrics/` directory
- [`../sunset_decisions_log.md`](../sunset_decisions_log.md) — historical sunset decisions log (this PR's `decisions_log.md` is the canonical replacement)
- [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) — empirical inventory of `_p2p`/`_artemis` consumption in nextgen + QH
- [`../wallet_label_utilization_audit.md`](../wallet_label_utilization_audit.md) — deeper audit of the 8 wallet-dependent `labeled_transfer_type` values
- [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" — canonical eoa-join verdict (PR #4736)
- [`../legacy_methodology/`](../legacy_methodology/) — historical SQL archaeology for legacy filter sets (retained as reference for `_scrubbed` spec)

## Relevant PRs

- **#4724** — D1 dispatch (ETH parity rollout sequencing)
- **#4727** — Bootstrap (legacy dim → nextgen seed migration)
- **#4731** — `trace-contract-pair-upstream` methodology skill (analyst dispatch)
- **#4733** — ratified flavor design docs (this `flavors/` directory)
- **#4734** — A1 spine bug fix (Peter): `ROW_NUMBER` partition by chain corrected; supply rows expand 34x post-merge
- **#4735** — drift-fix (banners + INDEX + inventory + sunset_decisions_log)
- **#4736** — EOA partial drop: supply-cube joins drop (`p2p_supply_*` were `_p2p` flavor mirrors); labeled-view joins stay (load-bearing for `labeled_transfer_type`)
- **#4737** — closed (no surviving artifact)
