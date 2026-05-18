# `_scrubbed` Flavor

**Status:** Ratified 2026-05-18 (Chris tg 4569).
**One-line definition:** legacy `_all` arm methodology recreation — mirrors the legacy `_all` pipeline arm (NOT the legacy `_artemis` pipeline arm, which is sunset entirely).

## Pipeline arm correspondence

Legacy stablecoin metrics ship in three distinct PIPELINE ARMS (not just filter labels):

- **Legacy `_all` arm** — source: `macros/stablecoins/stablecoin_metrics_all.sql`. Thin: applies `transfer_volume > 0` + pricing via `waterfall_stablecoin_prices` (COALESCE-to-1 for missing prices). Self-transfer / intra-CEX / MEV exclusions: NONE in the metric macro itself. Upstream `fact_<chain>_stablecoin_transfers` provides the base transfer rows.
- **Legacy `_artemis` arm** — source: `macros/stablecoins/stablecoin_metrics_artemis.sql`. SEPARATE pipeline arm with MEV category exclusion, intra-CEX/MM same-app tx-level exclusion, and rank-1 transfer collapse per tx. **NOT mirrored in nextgen `_scrubbed`.**
- **Legacy `_p2p` arm** — source: `macros/stablecoins/stablecoin_metrics_p2p.sql`. Transfer-type subset (wallet-to-wallet + cex_deposit/withdrawal minus intra-CEX). **NOT mirrored in nextgen `_scrubbed`.**

**`_scrubbed` corresponds to legacy `_all` ONLY.** The thin legacy `_all` filter set is mirrored via the nextgen `legacy_all_filter.sql` macro + the parity cube (`parity_agg_daily_evm_token_transfer_metrics.sql`). `_artemis` and `_p2p` arm methodologies are sunset entirely from nextgen consumption.

## Filter set

Per Chris tg 4569 explicit ratify, `_scrubbed` applies the legacy `_all` arm's filter set — nothing more, nothing less. The exact filter inventory:

**Filters confirmed empirically in the legacy `_all` arm:**
1. **`transfer_volume > 0`** (NULL/zero amount filter) — source: `stablecoin_metrics_all.sql:16`. Mirrored in nextgen `legacy_all_filter.sql` as `amount_usd_legacy IS NOT NULL AND > 0`.
2. **COALESCE-to-1 for missing prices** — source: `waterfall_stablecoin_prices.sql:39` `else 1` fallback. Mirrored in nextgen `legacy_all_filter.sql` as `amount_usd_legacy = coalesce(amount_usd, amount_native)`.

**OPEN: filter scope reconciliation between nextgen parity cube vs `legacy_all_filter.sql` macro.** The parity cube SQL (`parity_agg_daily_evm_token_transfer_metrics.sql`) may apply additional inline filters (e.g., self-transfer exclusion via `from_address != to_address`, intra-CEX tx-level same-app exclusion via sub-category/application ID matching) that are NOT present in the thin `legacy_all_filter.sql` macro. If so, the parity cube is more-filtered than the macro and may not be a pure legacy `_all` mirror. Empirical match within 0.05% on USDe ETH 2026-05-16 (parity $409.6M vs legacy `_all` $409.8M) suggests the over-filtering is small at scale for USDe, but may diverge for contracts with more self-transfer or intra-CEX activity. **Pre-cutover audit recommended** to reconcile parity cube vs macro filter scope.

Upstream `fact_<chain>_stablecoin_transfers` may apply additional row-level filters (e.g., premint/bridge address exclusion) that are baked in before the metric macro runs. Those are inherited transparently by `_scrubbed`.

## What is EXPLICITLY NOT in `_scrubbed` (per tg 4569)

- ❌ **No MEV category exclusion** (that's `_artemis` arm's job, `stablecoin_metrics_artemis.sql:51`)
- ❌ **No intra-CEX/MM same-app tx-level exclusion broader than tx-level** (that's `_artemis` arm's job, lines 53-65)
- ❌ **No rank-1 transfer collapse per tx** (that's `_artemis` arm's job, lines 59-76)
- ❌ **No Ethena `contract_to_contract` removal** (that's `_artemis` arm's job)
- ❌ **No transfer-type subsetting** (that's `_p2p` arm's job)

The `_artemis` arm represents ~7.7% of USDC volume and ~14.0% of USDT volume reduction vs `_all` (per historical decomp). Consumers needing those `_artemis` semantics continue to query the legacy `fact_<chain>_stablecoin_metrics_artemis` table on disk — no nextgen rebuild planned.

## `_scrubbed` does NOT require `is_wallet`

**Empirically verified** via `nextgen_dbt/macros/evm/classify_labeled_transfer_type.sql:54-87` trace. The legacy `_all` arm filter set (NULL/zero + COALESCE-to-1) doesn't reference EOA-vs-contract distinction. Self-transfer exclusion (if applied inline by parity cube) uses `from_address != to_address` (NOT `is_wallet`). Intra-CEX exclusion (if applied inline by parity cube) uses sub-category + application IDs (NOT `is_wallet`).

Confirmed by the PR #4736 audit: supply-cube EOA joins are only needed for `p2p_supply_*` columns, which are `_p2p` arm mirrors, NOT `_scrubbed`. See [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" for the canonical EOA-join verdict.

## What this is good for

- **Migration parity with legacy `_all` arm** — `_scrubbed` should equal legacy `_all` arm output within tolerance (empirically ~0.05% diff for USDe ETH 5/16).
- **Default "reasonable" semantic** — consumers who want the legacy-default flavor without the extra `_artemis` arm opinions get `_scrubbed`.
- **QH migration-validation** — `status_lg_scrubbed` (formerly `status_lg_parity`) is the SOLE migration axis post-cutover. The diff axis is `nextgen _scrubbed` ↔ `legacy _all`.

## What this is NOT good for

- **"All economic activity" view** — `_scrubbed` drops NULL/zero rows and (potentially) self-transfers + intra-CEX flows per parity cube inline filters. Use `_raw` if you want the full universe.
- **Legacy `_artemis` value reproduction** — `_scrubbed` does NOT include MEV exclusion, Ethena c2c removal, or broader intra-CEX/MM same-sub-category exclusion. Consumers needing `_artemis` arm values continue to query the legacy `fact_<chain>_stablecoin_metrics_artemis` table directly; no nextgen rebuild planned.
- **Methodology-research questions** — `_scrubbed` is a single filter set; for analyzing how filter choices change values, query the labeled view directly with bespoke predicates.

## Materialization

`_scrubbed` is a **column in the single materialized cube `agg_daily_token_transfer_metrics`**, paired with `_raw`. Per Chris tg 4564 + tg 4569 single-cube architecture: same row pass, two paired aggregations. **No separate parity cube post-cutover** (the parity cube becomes obsolete once `_scrubbed` ships in production).

See [`raw.md`](raw.md) for the paired `_raw` column definition.
See [`migration_from_legacy.md`](migration_from_legacy.md) for the cube-design rationale.

## Edge case: COALESCE-to-1 pricing fallback

Unlike `_raw` (which keeps `transfer_volume_raw_usd` NULL when pricing is missing), `_scrubbed` applies the legacy `_all` arm COALESCE-to-1 behavior — it uses `coalesce(amount_usd, amount_native)` to populate USD values, with implicit $1 assumption for unpriced stablecoins. This mirrors the legacy `_all` arm output and enables clean parity comparison.

Trade-off: `_scrubbed` USD values may overstate volume for genuinely-unpriced tokens. Consumers query `_raw` for honest pricing-gap signals and `_scrubbed` for legacy parity.

## Empirical reference

USDe on ETH 2026-05-16:
- legacy `_all` arm (`fact_ethereum_stablecoin_metrics_all`): $409.8M
- current parity cube (≈ future `_scrubbed` column): $409.6M (~0.05% off, within tolerance — validates `_scrubbed` design)
- production cube (`_raw`): $579M (+41% larger, includes c2c flow)

The ~0.05% gap between legacy `_all` and parity cube is the implementation residual; expected to remain (or improve) after the cube migration. Worth a Peter pre-cutover audit to reconcile the parity cube's inline filter scope vs the thinner `legacy_all_filter.sql` macro.

Legacy `_artemis` arm value for USDe ETH 2026-05-16 = $294.5M (-28% vs `_all`, due to MEV exclusion + intra-CEX + rank-1 collapse). **NOT inherited into `_scrubbed`** — `_scrubbed` mirrors `_all`, not `_artemis`.

## PRs landed

- **#4733** — ratified `_scrubbed` semantic (= legacy `_all` arm recreation)
- **#4736** — EOA partial-drop audit confirms `_scrubbed` does NOT need `is_wallet` (supply-cube EOA joins existed solely to power the `p2p_supply_*` columns — `_p2p` arm mirrors — and were dropped alongside those columns; `_scrubbed` never depended on them)

## Open audit items

1. **Parity cube vs `legacy_all_filter.sql` macro scope reconciliation** (Peter pre-cutover). Parity cube SQL may apply inline self-transfer + intra-CEX filters that the thinner macro does not. If so, parity cube is over-filtered vs legacy `_all`. Empirical match within 0.05% on USDe suggests the over-filtering is small at scale but may diverge for contracts with more self-transfer / intra-CEX activity.
2. **Upstream `fact_<chain>_stablecoin_transfers` filter inventory** (audit). What row-level filters does the base transfers fact apply before reaching the metric macro? Premint/bridge address exclusion is one; others to be confirmed.
3. **`_scrubbed` COALESCE-to-1 retention post-legacy-decom** (defer). Once legacy is fully decommissioned, consider whether to keep the implicit-$1 fallback or switch to nextgen pricing-gap discipline (NULL USD when pricing missing). Per Chris tg 4569: RETAIN for cutover; revisit post-decom.
