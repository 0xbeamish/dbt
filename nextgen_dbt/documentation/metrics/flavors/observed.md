# `_observed` Flavor

> **⚠️ Post-#4988 supersession (supply-side only).** The transfer-side `_observed` flavor documented below remains the canonical shape for the transfer-metrics cubes. **Supply-side cubes departed from this design in PR #4988** — they now ship `total_*` columns instead of `supply_usd_raw` / `holder_count_raw`. Current canonical supply architecture: [`../nextgen_architecture/quality_hub_data_structure.md`](../nextgen_architecture/quality_hub_data_structure.md) §3.

**Status:** Ratified.
**One-line definition:** every labeled transfer counted, no methodology filters applied. The honest-flow metric.

## Filter set

**None.** The `_observed` metric column is a straight aggregation over `vw_evm_token_transfers_labeled` with only the universe filter applied (`token_asset_class = 'stablecoin'` for v1 cheat-filter scope):

```sql
SUM(amount_usd) AS transfer_volume_usd_observed,
SUM(amount_native) AS transfer_volume_native_observed,
COUNT(*) AS transfer_count_observed
```

No NULL/zero filter. No self-transfer exclusion. No intra-CEX exclusion. No transfer-type subsetting. No COALESCE-to-1 for missing prices (price-gap discipline preserved — `transfer_volume_usd_observed` NULLs when upstream price missing).

## What this includes

All `labeled_transfer_type` values emitted by `classify_labeled_transfer_type` macro (14 total):
- `p2p`, `cex_deposit`, `cex_withdrawal`, `cex_internal`, `defi_deposit`, `defi_withdrawal`, `wallet_to_contract`, `contract_to_wallet` (8 wallet-dependent labels per the `is_wallet` flag)
- `mint`, `burn`, `bridge_transfer`, `defi_internal`, `contract_to_contract`, `uncategorized` (6 non-wallet-dependent labels)

No edge case is silently dropped. Self-transfers (from=to), NULL-amount rows, zero-amount rows, intra-CEX flows — all flow through. SUM aggregations ignore NULLs but COUNT(*) tracks every row.

## What this is good for

- **"Honest economic flow" analytics** — when consumers want to see all transfer activity without methodology bias.
- **Diagnosing protocol-internal flows** — `contract_to_contract` volume is preserved, useful for analyzing Ethena mint/redeem mechanics, Pendle PT/YT routing, etc.
- **Universe-completeness checks** — `_observed` is the upper bound; if `_filtered` is too aggressive, comparing to `_observed` reveals which rows the filters drop.
- **Address-grain analysis** — raw transfer counts per address without filter contamination.

## What this is NOT good for

- **Cross-comparison to legacy `_all` values** — `_observed` runs higher than legacy `_all` (USDe ETH 2026-05-16: `_observed` = $579M vs legacy `_all` = $410M = +41% gap, driven by Ethena `contract_to_contract` flows that legacy filters drop via `amount_usd > 0` exclusion). Use `_filtered` for legacy parity comparisons.
- **"Wallet-only transfer volume" semantic** — `_observed` includes everything. If the consumer wants "only wallet-driven economic transfers," use `_filtered` (which drops most of these via the legacy filter set) or query the labeled view directly with bespoke filters on `labeled_transfer_type` + `is_from_wallet`/`is_to_wallet`.

## Materialization

`_observed` is a **column in the single materialized cube `agg_daily_evm_token_transfer_metrics`** (and its weekly/monthly + chain/symbol rollups), paired with `_filtered`. Per the ratified single-cube architecture: NOT a separate base table, NOT a separate parity-cube sibling. Both flavors emit from one SELECT-GROUP-BY pass over the labeled view via paired CASE-WHEN aggregations.

**Actual transfer column naming convention:** `<measure>_<unit>_<flavor>` (for example, `transfer_volume_usd_observed`, `transfer_volume_native_observed`, `transfer_count_observed`). Supply/holder cubes use the component-enumeration contract (`total_*`, `bridged_*`, `treasury_*`, `premint_*`, `peg_stability_*`, `wrap_mint_*`) instead of transfer flavors.

The cube preserves `labeled_transfer_type` in the grain so downstream consumers can derive any sub-flavor via CASE-WHEN at query time on the cube's columns directly.

See [`filtered.md`](filtered.md) for the paired `_filtered` column definition.
See [`migration_from_legacy.md`](migration_from_legacy.md) for the cube-design rationale and migration sequencing.

## Edge case: native vs USD pricing gaps

`_observed` USD values can be NULL when upstream pricing is missing for a (contract, date). This is the pricing-gap discipline from PR 1.2 — when `amount_usd` is NULL upstream, the cube doesn't fabricate a value via `COALESCE(amount_usd, amount_native)`. Native column is independent of pricing and populates whenever the labeled view has the row.

If consumers see `transfer_volume_usd_observed = NULL` but `transfer_volume_native_observed > 0`, that's the pricing-gap signal — see [`filtered.md`](filtered.md) for how `_filtered` handles the same case differently (legacy COALESCE-to-1 fallback).

## Empirical reference

USDe on ETH 2026-05-16: `transfer_volume_native_observed = 578,948,233` ($579M) vs legacy `_all` $410M. The +41% gap is structural — `contract_to_contract` rows from Ethena's mint/redeem mechanics that legacy filters drop. `_observed` preserves the honest flow; `_filtered` aligns with legacy.

USDT ETH 2026-05-16: `_observed` ~$8.03B vs legacy `_all` $7.81B (+2.78%). Smaller delta because USDT is p2p-dominant with less protocol-internal `contract_to_contract` flow.

## PRs landed

- **#4733** (this PR) — ratified `_observed` definition
- **#4734** (Peter) — A1 spine bug fix; `ROW_NUMBER` PARTITION BY chain; supply rows expand 34x post-merge (affects `_observed` cube supply column counts)
- **#4736** — EOA partial drop; supply cubes drop `is_wallet` join (no `_observed` impact — `_observed` never used `is_wallet`)
