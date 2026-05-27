# `_filtered` Flavor

> **⚠️ Post-#4988 supersession (supply-side only).** The transfer-side `_observed` + `_filtered` flavor pair documented below remains the canonical shape for the transfer-metrics cubes. **Supply-side cubes departed from this design in PR #4988** — they now ship `total_*` + 5 locked component triples (`bridged_*`, `treasury_*`, `premint_*`, `peg_stability_*`, `wrap_mint_*`) × `{supply_usd, supply_native, holders}`, with circulating supply DERIVED at the comparison-view layer via the `circulating_residual` macro (`total - sum(components)`). The `supply_usd_scrubbed` / `holder_count_scrubbed` / `holder_count_dust_filtered` columns described in §"Column shape examples" below NO LONGER EXIST on the production supply cubes. Current canonical supply architecture: [`../nextgen_architecture/quality_hub_data_structure.md`](../nextgen_architecture/quality_hub_data_structure.md) §3.

**Status:** ratified by Chris. Updated to reflect the metric-class-conditional filter set (transfer / supply / DAU / tokenholder), the `reserve_balance_zeroing` + `reserve_address_exclusion` umbrella for balance-grain metrics, and the mint/burn exclusion for DAU + chain-grain transfer metrics surfaced by PR #4594.
**One-line definition:** nextgen mirror of legacy methodology for the comparable arm — transfer-class metrics mirror legacy `_all` filter set; supply-class metrics mirror legacy `stablecoin_supply` semantic via the `reserve_address_exclusion` umbrella; DAU + chain-grain transfer additionally exclude mint/burn rows to match legacy upstream zeroing.
**QH naming convention:** `status_legacy_vs_scrubbed` (legacy `_all` ↔ nextgen `_filtered`) and `status_legacy_vs_raw` (legacy `_all` ↔ nextgen `_observed`), plus `status_scrubbed_vs_raw` for internal consistency. Three-axis migration-validation surface — ratified via PR #4830 (`qh-vocabulary-full-word-vs-pattern`). The wide cube's paired-column shape backs both `_filtered` and `_observed`; the parity cube has been retired.

## Pipeline arm correspondence

Legacy stablecoin metrics ship in three distinct PIPELINE ARMS (not just filter labels):

- **Legacy `_all` arm** — source: `macros/stablecoins/stablecoin_metrics_all.sql`. Thin: applies `transfer_volume > 0` + pricing via `waterfall_stablecoin_prices` (COALESCE-to-1 for missing prices). Self-transfer / intra-CEX / MEV exclusions: NONE in the metric macro itself. Upstream `fact_<chain>_stablecoin_transfers` provides the base transfer rows.
- **Legacy `_artemis` arm** — source: `macros/stablecoins/stablecoin_metrics_artemis.sql`. SEPARATE pipeline arm with MEV category exclusion, intra-CEX/MM same-app tx-level exclusion, and rank-1 transfer collapse per tx. **NOT mirrored in nextgen `_filtered`.**
- **Legacy `_p2p` arm** — source: `macros/stablecoins/stablecoin_metrics_p2p.sql`. Transfer-type subset (wallet-to-wallet + cex_deposit/withdrawal minus intra-CEX). **NOT mirrored in nextgen `_filtered`.**

**`_filtered` corresponds to legacy `_all` ONLY.** The thin legacy `_all` filter set is mirrored via the nextgen `legacy_all_filter.sql` macro (at `nextgen_dbt/macros/comparison/legacy_all_filter.sql`), consumed directly inside the production cube's paired `_filtered` CASE-WHEN aggregations. Parity cube source files have been retired (no `parity_agg_daily_evm_token_transfer_metrics.sql` exists). `_artemis` and `_p2p` arm methodologies are sunset entirely from nextgen consumption.

## Metric-class-conditional filter sets

`_filtered` is metric-class-aware. The legacy methodology mirror differs by what's being aggregated; one filter set does not fit every cube.

### Transfer-volume class — `agg_daily_evm_token_transfer_metrics`, `agg_daily_evm_token_metrics_chain`, `agg_daily_evm_token_metrics_chain_token`, weekly/monthly rollups

Mirrors legacy `_all` arm thin set:
1. **`amount_usd_legacy IS NOT NULL AND > 0`** (NULL/zero amount filter) — `legacy_all_filter.sql` mirror of `stablecoin_metrics_all.sql:16` `transfer_volume > 0`
2. **COALESCE-to-1 for missing prices** — `amount_usd_legacy = coalesce(amount_usd, amount_native)`; mirrors legacy `waterfall_stablecoin_prices.sql:39` `else 1` fallback

NO `reserve_balance_zeroing` application — transfers don't carry balance-level circulating semantics. Self-transfer + intra-CEX rows are INCLUDED (legacy `_all` keeps them; explicitly documented in `legacy_all_filter.sql` header to distinguish from the `_p2p` arm which drops both).

### Supply class — `agg_daily_evm_token_supply`, `agg_daily_evm_token_supply_chain`

Mirrors legacy `stablecoin_supply` semantic via `reserve_balance_zeroing`:
1. **`balance_native > 0`** (noise floor — drops sub-dollar float-precision residuals; not a methodology filter; applied to both `_filtered` and `_observed`)
2. **`reserve_balance_zeroing` zeroing** via `is_circulating_for_this_token = FALSE` → balance contribution zeroed (`reserve_address_exclusion` umbrella: `'treasury', 'bridge', 'peg_stability_mechanism', 'premint'`). See "`reserve_balance_zeroing` + `reserve_address_exclusion` umbrella" subsection below.
3. **COALESCE-to-1 for missing prices** (inherited via `vw_evm_address_balances_enriched` with C-path pricing; mirrors legacy waterfall fallback for stablecoins)
4. **Holder count discipline**: `COUNT(DISTINCT CASE WHEN is_circulating_for_this_token THEN address END)` (mirrors legacy zeroing propagation via `WHERE stablecoin_supply > 0`)

### DAU class — `unique_senders` on `agg_daily_evm_token_metrics_chain`

Mirrors legacy `unique_senders` over the `_all` arm row set, PLUS the mint/burn exclusion that legacy effectively applies via upstream zeroing (per PR #4594 finding):
1. Universe + legacy `_all` thin row filter (inherited from transfer-volume class)
2. **Mint/burn aggregation filter**: `COUNT(DISTINCT CASE WHEN transfer_category NOT IN ('mint', 'burn') THEN from_address END)`

See "Mint/burn exclusion for DAU + chain-grain transfer" subsection below.

### Tokenholder-count class — chain-grain `holder_count` on supply cubes

Mirrors legacy `stablecoin_tokenholder_count` semantic via `reserve_balance_zeroing` applied to COUNT DISTINCT:
1. **`balance_native > 0`** (noise floor)
2. **`COUNT(DISTINCT CASE WHEN is_circulating_for_this_token THEN address END)`** — `reserve_balance_zeroing` propagated into the COUNT via NULL-ignoring semantics

### Fees class — `agg_daily_evm_token_fees`

TBD. Not yet materialized with paired `_filtered`/`_observed` columns. Defer to fees-cube ratify dispatch. Lean: no `reserve_balance_zeroing` (fees are transaction-grain, not balance-grain); apply legacy thin row filter only.

## `reserve_balance_zeroing` + `reserve_address_exclusion` umbrella (supply + tokenholder)

`reserve_balance_zeroing` is the principle of zeroing balance contributions from addresses whose `contract_type` falls inside the **`reserve_address_exclusion` umbrella**: `('treasury', 'bridge', 'peg_stability_mechanism', 'premint')`. `reserve_balance_zeroing`'s mechanism in nextgen is the row-level flag `is_circulating_for_this_token` (= TRUE when the address is NOT in the umbrella).

**Legacy applied this PER CHAIN ASYMMETRICALLY** via `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39`:
- **ETH + TRON**: zero premint + bridge addresses (chain-level address-list lookup via `fact_<chain>_stablecoin_premint_addresses` + `_bridge_addresses`).
- **SOL / CELO / TON / SUI / POLYGON / AVALANCHE / APTOS / KAIA / KATANA / NEAR**: zero premint only.
- **All other chains**: NO zeroing.

**Nextgen `_filtered` applies the `reserve_address_exclusion` umbrella SYMMETRICALLY** on every chain. This makes nextgen MORE filtered than legacy on chains where legacy doesn't zero anything (treasury + peg_stability_mechanism categories have no legacy analog).

This is a **deliberate parity-vs-legacy delta** ratified by Chris. The umbrella expansion is the "circulating supply" definition Chris ratified for the wide cube — it includes premint alongside bridge, peg_stability_mechanism, and treasury, all flagged via the single `is_circulating_for_this_token` row-level attribute.

Empirical impact:
- ETH USDT/USDC: within parity-warn band post-#4581 seed reclassification.
- Non-ETH/TRON chains: structural drift expected (nextgen excludes `reserve_address_exclusion` umbrella that legacy keeps). Documented in `definitions/supply.md` "Drift expectation" + `legacy_methodology/asymmetries_verified.md`.

## Mint/burn exclusion for DAU + chain-grain transfer (PR #4594)

Legacy `_all` arm effectively excludes mint/burn rows via a TWO-STEP upstream mechanism:
1. `macros/stablecoins/agg_chain_stablecoin_transfers.sql:423-425` zeros `transfer_volume` for mint/burn rows.
2. `macros/stablecoins/stablecoin_metrics_all.sql:16` filters `transfer_volume > 0` — which after step 1 is FALSE for mint/burn rows → dropped.

The nextgen `legacy_all_filter.sql` macro mirrors only the **surface** `> 0` filter on `amount_usd_legacy`, NOT the upstream zeroing. Net effect: mint senders (`0x0`) + burn-receiving senders LEAK through `_filtered` aggregations relative to legacy. PR #4594 surfaced this on `stablecoin_dau` parity arm — USDY 30-day gap = 66 distinct-sender count pre-fix; ETH stablecoin diverging-contract count 43 → 17 (the residual 17 are non-mint/burn root causes — universe drift + premint addresses + non-USD-peg pricing).

**Ratified resolution:** `_filtered` aligns with legacy by excluding `transfer_category IN ('mint', 'burn')` rows from DAU + chain-grain transfer aggregations. Applied as a CASE-WHEN inside the aggregation expression at the materialization layer (wide cube), or inside the comparison view's CTE pre-wide-cube (PR #4594's choice for the parity surface).

**Magnitude of impact (empirical reference)**: +1 to +4 distinct senders per chain-day per stablecoin contract if the filter were absent.

**Filter location**: the mint/burn exclusion lives INSIDE the consuming aggregation (DAU CASE-WHEN, chain-grain transfer CASE-WHEN), NOT in the shared `legacy_all_filter.sql` macro. The macro is consumed by parity cubes that emit `mint_volume_usd` / `burn_volume_usd` per-bucket columns and need the mint/burn rows present. Pattern matches the existing `vw_comparison_stablecoin_transfer_volume_all` which applies `labeled_transfer_type NOT IN ('mint', 'burn')` at the view layer for the same reason.

**Semantic tension (documented for future revision)**: minters and burners ARE active addresses on chain — they signal real protocol activity (Tether treasury mint, MakerDAO redeem). Legacy convention treats these as mechanical issuer-flow rather than user-activity DAU. The `_filtered` flavor inherits legacy convention; if the canonical definition of "active addresses" shifts to include mechanical minters, future revisions should reconsider. For now: `_filtered` excludes; `_observed` includes. Consumers needing the "all active addresses including issuers" semantic read `_observed`; consumers needing legacy-equivalent parity read `_filtered`.

**Deferred follow-up**: PR #4594 explicitly defers premint-sender exclusion ("needs `fact_ethereum_stablecoin_premint_addresses` registered as a `LEGACY_PROD` source"). Whether legacy DAU on ETH/TRON additionally excludes premint senders upstream via the same zeroing mechanism is open; investigate post-cutover if a residual gap surfaces on premint-active contracts.

## What is EXPLICITLY NOT in `_filtered`

Across all metric classes:
- ❌ **No MEV category exclusion** (that's `_artemis` arm's job, `stablecoin_metrics_artemis.sql:51`)
- ❌ **No intra-CEX/MM same-app tx-level exclusion broader than tx-level** (that's `_artemis` arm's job, lines 53-65)
- ❌ **No rank-1 transfer collapse per tx** (that's `_artemis` arm's job, lines 59-76)
- ❌ **No Ethena `contract_to_contract` removal** (that's `_artemis` arm's job)
- ❌ **No transfer-type subsetting** (that's `_p2p` arm's job)

Class-specific exclusions:
- ❌ **Transfer-volume `_filtered`**: no `reserve_balance_zeroing`. Transfers don't apply balance-level circulating semantics. (`reserve_balance_zeroing` lives on the supply + tokenholder classes only.)
- ❌ **Supply `_filtered`**: no self-transfer / intra-CEX / mint-burn exclusions — those concepts are flow-level, not balance-level.
- ❌ **DAU `_filtered`**: no `reserve_balance_zeroing` on senders. Legacy doesn't apply this; nextgen parity doesn't either. Treasury senders count as active addresses in the legacy mirror.

The `_artemis` arm represents ~7.7% of USDC volume and ~14.0% of USDT volume reduction vs `_all` (per historical decomp). Consumers needing those `_artemis` semantics continue to query the legacy `fact_<chain>_stablecoin_metrics_artemis` table on disk — no nextgen rebuild planned.

## `_filtered` does NOT require `is_wallet`

**Empirically verified** via `nextgen_dbt/macros/evm/classify_labeled_transfer_type.sql:54-87` trace. The legacy `_all` arm filter set (NULL/zero + COALESCE-to-1 + mint/burn exclusion at consumer) doesn't reference EOA-vs-contract distinction. Self-transfer exclusion (if applied inline by parity cube) uses `from_address != to_address` (NOT `is_wallet`). Intra-CEX exclusion (if applied inline by parity cube) uses sub-category + application IDs (NOT `is_wallet`).

Confirmed by the PR #4736 audit: supply-cube EOA joins are only needed for `p2p_supply_*` columns, which are `_p2p` arm mirrors, NOT `_filtered`. See [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" for the canonical EOA-join verdict.

## What this is good for

- **Migration parity with legacy `_all` arm** — `_filtered` should equal legacy `_all` arm output within tolerance (empirically ~0.05% diff on USDe ETH transfer-volume; +1-4 per-day DAU gap absent the PR #4594 mint/burn filter).
- **Default "reasonable" semantic** — consumers who want the legacy-default flavor without the extra `_artemis` arm opinions get `_filtered` / `nextgen_filtered`.
- **QH migration-validation** — the legacy compatibility axis is still named `status_legacy_vs_scrubbed`, but it now reads the `_filtered` cube columns. The canonical QH series label is `nextgen_filtered`.

## What this is NOT good for

- **"All economic activity" view** — `_filtered` drops NULL/zero rows, mint/burn rows for DAU, and reserve-address components for supply/tokenholder comparison residuals. Use `_observed` transfer columns or `total_*` supply/holder columns when you want the full cube universe.
- **Legacy `_artemis` value reproduction** — `_filtered` does NOT include MEV exclusion, Ethena c2c removal, or broader intra-CEX/MM same-sub-category exclusion. Consumers needing `_artemis` arm values continue to query the legacy `fact_<chain>_stablecoin_metrics_artemis` table directly; no nextgen rebuild planned.
- **Methodology-research questions** — `_filtered` is a single ratified filter set per metric class; for analyzing how filter choices change values, query the labeled view directly with bespoke predicates.

## Materialization

`_filtered` is a **column flavor on the single materialized cube family**, paired with `_observed`. Per ratified single-cube architecture: same row pass, two paired aggregations per metric class. Parity cube source files have been retired.

**Actual transfer wide-cube column naming** is `<measure>_<unit>_<flavor>`:
- `transfer_volume_usd_observed` + `transfer_volume_usd_filtered`
- `transfer_volume_native_observed` + `transfer_volume_native_filtered`
- `transfer_count_observed` + `transfer_count_filtered`
- `unique_senders_observed` + `unique_senders_filtered`

Supply/holder cubes do not use `_observed`/`_filtered`; they use the component
enumeration contract: `total_*`, `bridged_*`, `treasury_*`, `premint_*`,
`peg_stability_*`, and `wrap_mint_*`. Circulating supply/holders are derived as
`total - components` in comparison/QH surfaces.

Legacy QH compatibility views may still expose `nextgen_raw_value` /
`nextgen_scrubbed_value`. Those are compatibility labels over the canonical
`nextgen_observed` / `nextgen_filtered` semantics.

See [`observed.md`](observed.md) for the paired `_observed` column definition. See [`migration_from_legacy.md`](migration_from_legacy.md) for the cube-design rationale.

## Edge case: COALESCE-to-1 pricing fallback

Unlike `_observed` (which keeps USD columns NULL when pricing is missing), `_filtered` applies the legacy `_all` arm COALESCE-to-1 behavior — it uses `coalesce(amount_usd, amount_native)` to populate USD values, with implicit $1 assumption for unpriced stablecoins. This mirrors the legacy `_all` arm output and enables clean parity comparison.

Trade-off: `_filtered` USD values may overstate volume for genuinely-unpriced tokens. Consumers query `_observed` / `nextgen_observed` for honest pricing-gap signals and `_filtered` / `nextgen_filtered` for legacy parity.

## Empirical reference

**Transfer-volume** (USDe on ETH 2026-05-16):
- legacy `_all` arm (`fact_ethereum_stablecoin_metrics_all`): $409.8M
- production cube `transfer_volume_native_filtered` (validated via parity cube proxy at ratify time): $409.6M (~0.05% off, within tolerance — validates `_filtered` design)
- production cube `transfer_volume_native_observed`: $579M (+41% larger, includes c2c flow)

The ~0.05% gap between legacy `_all` and the `_filtered` column is the implementation residual; the parity cube has since been retired in favor of the paired-column shape on the production cube.

Legacy `_artemis` arm value for USDe ETH 2026-05-16 = $294.5M (-28% vs `_all`, due to MEV exclusion + intra-CEX + rank-1 collapse). **NOT inherited into `_filtered`** — `_filtered` mirrors `_all`, not `_artemis`.

**Supply** (ETH USDT/USDC):
- Within parity-warn band post-#4581 seed reclassification.
- Non-ETH/TRON chains: structural drift attributable to `reserve_address_exclusion` umbrella symmetric application vs legacy chain-asymmetric premint+bridge.
- This is expected — `_filtered` for supply is NOT a 1:1 legacy mirror by design (per `reserve_balance_zeroing` + `reserve_address_exclusion` umbrella ratify); see `definitions/supply.md` "Drift expectation".

**DAU** (USDY 30-day window, pre + post PR #4594):
- Pre-fix: sum of absolute parity gap = 66 distinct senders over 30 days
- Post-fix (mint/burn excluded): sum of absolute parity gap = 0
- ETH stablecoin diverging-contract count: 43 → 17 (residual 17 are non-mint/burn root causes — universe drift + premint addresses + non-USD-peg pricing; separately tracked)

## PRs landed

- **#4733** — ratified `_filtered` semantic (= legacy `_all` arm recreation)
- **#4736** — EOA partial-drop audit confirms `_filtered` does NOT need `is_wallet` (supply-cube EOA joins existed solely to power the `p2p_supply_*` columns — `_p2p` arm mirrors — and were dropped alongside those columns; `_filtered` never depended on them)
- **#4594** — `nextgen_scrubbed` DAU + chain-grain transfer parity arm: `transfer_category NOT IN ('mint', 'burn')` exclusion applied at consumer-view layer (mirrors legacy two-step upstream zeroing). Wide cube absorbs this filter into the `_filtered` aggregation CASE-WHEN post-cutover.

## Open audit items

1. **Parity cube vs `legacy_all_filter.sql` macro scope reconciliation** (transfer-volume class) — RESOLVED by parity cube retirement. The paired `_filtered` column on the production cube consumes the `legacy_all_filter()` macro directly; there is no longer an inline parity-cube filter scope to reconcile. Self-transfer + intra-CEX semantics enter through the upstream labeled-view `is_*_circulating` flags (Phase 3 Option B), not via cube-level inline filters.
2. **Upstream `fact_<chain>_stablecoin_transfers` filter inventory**. What row-level filters does the base transfers fact apply before reaching the metric macro? Premint/bridge address exclusion is one; others to be confirmed.
3. **`_filtered` COALESCE-to-1 retention post-legacy-decom**. Once legacy is fully decommissioned, consider whether to keep the implicit-$1 fallback or switch to nextgen pricing-gap discipline (NULL USD when pricing missing). Ratified RETAIN for cutover; revisit post-decom.
4. **DAU premint-sender exclusion** (deferred per PR #4594 footnote). Whether legacy DAU on ETH/TRON additionally excludes premint senders upstream is open. Investigate post-cutover if a residual gap surfaces on premint-active contracts.
5. **`reserve_address_exclusion` enum finality**. Confirm `('treasury', 'bridge', 'peg_stability_mechanism', 'premint')` is the closed set for the supply + tokenholder `_filtered` filter. Any future addition (e.g., a new `contract_type` like `restricted` or `lock_box`) should explicitly join the umbrella OR be excluded; not silently inferred.
6. **Future-revision pointer — semantic tension on mint/burn DAU**: minters and burners are real on-chain activity. Legacy convention treats them as mechanical, hence excluded. If consumer feedback or a future semantic ratify shifts the canonical "active addresses" definition, the `_filtered` DAU CASE-WHEN should be revisited. Recommend keeping the current legacy mirror until/unless explicit ratify shift.
