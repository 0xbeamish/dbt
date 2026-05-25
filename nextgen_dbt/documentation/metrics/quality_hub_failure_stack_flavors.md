# Quality Hub Failure-Stack — Flavor Taxonomy

> **⚠️ Post-#4988 supersession (supply-side column references).** Worked examples in this doc reference the pre-component-enumeration supply-cube column `supply_usd_scrubbed`. That column NO LONGER EXISTS on the production supply cubes — `supply_usd_scrubbed` was replaced by component-enumeration (`total_supply_usd` + 5 component triples), with circulating supply DERIVED at the comparison-view layer via the [`circulating_residual` macro](../../macros/comparison/circulating_residual.sql) as `total - sum(components)`. The PR-#4877 fix described in the XAUt worked example below is still architecturally valid (the `token_issuer_held` crosswalk now drives the `treasury_supply_usd` component, which `circulating_residual` subtracts) — only the column name in the delta-vs-legacy framing has changed. Read references to `supply_usd_scrubbed` in the worked examples as "the circulating-supply value produced by the comparison layer" (which today is the `nextgen_scrubbed_value` column on `agg_comparison_chain_contract_date`). See [`nextgen_architecture/quality_hub_data_structure.md`](nextgen_architecture/quality_hub_data_structure.md) §3 for current state.

**Status:** Living taxonomy. As of first publication captures three per-token flavors, three adjacent categories that share triage surface but distinct fix shapes, and one meta-dimension (legacy source provenance) that intersects every flavor.
**Audience:** Engineers triaging Quality Hub FAIL entries; skill development for Quality Hub triage automation; future Quality Hub cube buildouts that need to reason about expected vs unexpected divergence shapes.
**Scope:** Categorizes per-token Quality Hub FAIL patterns on `agg_comparison_chain_contract_date` and the underlying `vw_comparison_*` surfaces. Each flavor has a distinct root cause, distinct fix shape, and distinct mitigation discipline.

**Naming note (durable labels).** Flavors and adjacent categories are named by SEMANTIC EFFECT or EXPLICIT CATEGORY — readers should be able to understand the label cold from its name alone. Previous internal decoder-ring labels (`F1` / `F2` / `F2a` / `F2b` / `F2c` / `F3` / `A1` / `A2` / `A3` / `Fork C5` / `Fork F` / `Fork A` / `Fork B`) are preserved in the [Legacy label mapping](#legacy-label-mapping) section below so historical planning docs remain searchable.

---

## Legacy label mapping

Two dual mapping tables preserved at the top of the doc for search-discoverability — older planning docs, PR descriptions, and Slack history reference the old labels. Both tables map old → new exactly.

### Legacy F-code / A-code mapping

| Legacy label | Durable name |
|---|---|
| F1 | `legacy_narrower_filter` |
| F2 (umbrella) | `seed_coverage_gap` |
| F2a | `cg_override_missing` |
| F2b | `chain_contract_identity_missing` |
| F2b-chain-uniform | `chain_contract_identity_missing` — Tier 1 sub-classification (chain-wide decimals override missing) |
| `decimals_fallback_missing` / F2b-decimals | `decimals_fallback_missing` — Tier 2/3 sub-classification (token CG-absent; missing decimals cascade NULL through the `coalesce(c.enforced_token_decimals, cm.decimals, pc_token.decimals)` chain; preferred Tier 3 fix in `protocol_contracts_seed.csv`) |
| F2b-cg-wrong | `chain_contract_identity_missing` — Tier 2 OVERRIDE sub-classification (same gap pattern as `cg_override_missing`) |
| F2b-protocol-missing-only | `chain_contract_identity_missing` — Tier 3 ADD sub-classification (protocol taxonomy missing) |
| F2c | `issuer_relationship_missing` |
| F3 | `legacy_categorical_undercounting` |
| A1 | `pricing_feed_daily_lag` |
| A2 | `tokenholder_dust_filter_artifact` |
| A3 | `dau_cube_source_mismatch` |

### Legacy Fork-code mapping

| Legacy label | Durable name |
|---|---|
| Fork C5 | `reserve_address_exclusion` (treasury / bridge / peg_stability_mechanism / premint) |
| Fork F | `reserve_balance_zeroing` (the mechanism that zeros balance contributions for addresses in the reserve umbrella) |
| Fork A (under `legacy_categorical_undercounting`) | `tighten_scrubbed_to_legacy_categories` |
| Fork B (under `legacy_categorical_undercounting`) | `document_methodology_delta` |

---

## TL;DR

| Flavor | Direction | Magnitude band | Root cause | Fix shape |
|---|---|---|---|---|
| **`legacy_narrower_filter`** | nextgen > legacy | +50% to +99% | Legacy's curated holder universe excludes addresses nextgen captures from the raw on-chain pool | Crosswalk seed entry to mark divergent addresses as non-circulating |
| **`seed_coverage_gap`** | either direction | -100% to +16% | Missing rows in dim/seed files; nextgen can't reproduce identity / exclusion semantics legacy gets implicitly | Per-token seed-add to the appropriate seed (varies by sub-flavor) |
| **`legacy_categorical_undercounting`** | nextgen > legacy | +1% to +20% (structural) | Legacy's `_all` filter set excludes transfer categories nextgen `_scrubbed` retains (e.g., contract-to-contract) | Decision: `tighten_scrubbed_to_legacy_categories` or `document_methodology_delta` (Quality Hub threshold adjustment) |

**Three adjacent categories** — share Quality Hub triage surface but distinct shape (separate sections below):

| Category | Why distinct |
|---|---|
| **`pricing_feed_daily_lag`** | Universal across all USD-denominated metrics on the current date; not a per-token signature; native columns unaffected |
| **`tokenholder_dust_filter_artifact`** | Legacy threshold is an accidental USD-cent storage precision artifact, not intentional product semantic; affects holder_count metric class only |
| **`dau_cube_source_mismatch`** | Quality Hub comparison view derives from labeled view instead of the address_metrics cube; pure plumbing fix |

**Meta-dimension that intersects every flavor:** `legacy_source ∈ {our_compute, vendor_pass_through}`. Whether the legacy number we're diffing against was computed inside our pipeline (Flipside-staged but transformed in-warehouse) or accepted directly from an upstream vendor changes the available fix paths. See [§Meta-dimension](#meta-dimension--legacy-source-provenance) below.

---

## Flavor — `legacy_narrower_filter`

**Direction:** nextgen > legacy. Often extreme (+50% to +99%+).

**Mental model.** Both pipelines start from the same raw on-chain transfer/balance pool, but legacy's silver/balance layer applies a curated address filter that drops a meaningful subset. Nextgen `_scrubbed` doesn't apply that filter natively, so it surfaces a wider holder set. The fix isn't "legacy is wrong" — it's "nextgen needs to know which addresses legacy implicitly drops, expressed as crosswalk seed rows."

**Empirical signature** (EURT/eth):

| Stage | Address count |
|---|---:|
| Raw on-chain holder pool | 8,382 |
| Legacy silver pipeline | 1,422 |
| Nextgen `_scrubbed` (pre-fix) | 1,937 |
| Nextgen `_scrubbed` after adding 2 crosswalk seed rows | 1,415 |
| **Resulting diff vs legacy** | **~0.5% — PASS** |

The pre-fix nextgen address count was ~36% above legacy, and `supply_usd_scrubbed` ran +99.5% above legacy because the divergent addresses presumably held disproportionately large balances. Post-fix the address sets align to within the Quality Hub PASS threshold.

**Examples sharing this signature** (representative; not exhaustive):

| Token | `supply_usd_scrubbed` delta vs legacy |
|---|---:|
| EURT/eth | +99.5% |
| USDX/eth | +98.3% |
| IDRT/eth | +55.7% |

**Fix shape.** Add rows to `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_token_relationships_seed.csv` (or the canonical crosswalk seed for the relevant address class) tagging the divergent addresses with the right `relationship_type` value (`token_issuer_held`, `bridge_address`, `pegkeeper`, etc.). The NOT EXISTS anti-join in `vw_evm_address_balances_enriched` then fires for those addresses → `is_circulating_for_this_token = false` → `supply_*_scrubbed` drops to legacy levels.

See `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md` for the `relationship_type` vocabulary.

**Diagnostic procedure.**

1. Confirm the three-tier shape: raw pool > nextgen scrubbed > legacy. The three-tier structure rules out `seed_coverage_gap` and `legacy_categorical_undercounting` cleanly.
2. Diff the address sets between nextgen scrubbed and legacy; identify the divergent addresses.
3. Classify each divergent address into a `relationship_type` value.
4. Add seed rows + run the slim-slice iteration runbook (`nextgen_dbt/models/metrics/CLAUDE.md`).

**Meta-dimension note.** When `legacy_source = vendor_pass_through` (e.g., Flipside-state-based ETH stablecoin balances), `legacy_narrower_filter`'s "legacy narrower" is really "vendor narrower" — our fix shape is "match the vendor's exclusion set by adding crosswalk rows on our side." We cannot directly fix legacy because we don't control the vendor pipeline.

---

## Flavor — `seed_coverage_gap`

**Direction:** Either, depending on which seed is missing. Nextgen ≈ 0 (legacy way higher) when the missing seed is identity/pricing-related; nextgen > legacy when the missing seed is an exclusion crosswalk that legacy implicitly applies.

**Mental model.** Legacy's pipeline (often vendor-sourced) implicitly resolves identity, pricing, and exclusions via the vendor's curated stablecoin-contracts list. Nextgen rebuilds the same identity/exclusion semantics via dim seeds. When a seed row is missing, nextgen's downstream views either fail to resolve pricing (→ `supply_usd ≈ 0`) or fail to exclude the right addresses (→ over-counts).

### Sub-flavor — `cg_override_missing` (canonical override missing — CG mis-classification)

- **Seed file:** `nextgen_dbt/models/dimensions/coingecko/token_contracts/seeds/coingecko_canonical_overrides_seed.csv`
- **When this applies:** CoinGecko emits a row for the `(chain, contract_address)` tuple but the `coingecko_token_id` it assigns is wrong (wrapped variants tagged as the underlying asset; symbol collisions; multi-coin CG IDs pointing at the wrong token).
- **Symptom:** Nextgen `_scrubbed ≈ 0` (or, when the mis-classification routes to a real-but-wrong coin_id, severely drift-y rather than zero-collapsed).
- **Why:** the override seed pins the canonical `coingecko_token_id` at the view layer via `vw_coingecko_token_contracts_canonical`. Without the override row, downstream pricing observations route through the wrong CG coin_id → wrong / missing price → USD aggregations diverge.
- **Worked example.** A wrapped-apecoin contract that CG mis-routes to apecoin's canonical coin_id (rather than the wrapped variant's own coin_id) — the override pins the wrapped contract to the wrapped coin_id; pricing observations route through the correct coin_id.
- **Naming overlap:** `cg_override_missing` (formerly F2a) IS the same gap pattern as F2b-cg-wrong below. Both labels appear in active docs; the seed file and the fix shape are identical. The `chain_contract_identity_missing` umbrella's 4-way subdivision is the post-#4906 framing that exposes the seed-routing question; `cg_override_missing` is the legacy umbrella name retained for cross-doc compatibility.

### Sub-flavor — `chain_contract_identity_missing` — Tier-driven seed-routing for CG-coverage / decimals-fallback gaps

`chain_contract_identity_missing` is the umbrella for nextgen-seed-coverage gaps that route by the three-tier decimals waterfall in the pricing surface:

```
amount_native = transfer_raw_value / pow(10, coalesce(c.enforced_token_decimals, cm.decimals, pc_token.decimals))
```

Each tier sources from a different dim and seed; failure at all three tiers produces the zero-collapse symptom (`NULL amount_native → NULL amount_usd → zero USD contribution`). The umbrella splits into four named sub-classifications routed by gap signature; the full waterfall + the four-seed landscape is documented in [`nextgen_architecture/seed_landscape_decimals_waterfall.md`](nextgen_architecture/seed_landscape_decimals_waterfall.md).

> **Naming-sweep deferral.** The four `F2b-*` sub-labels below (`F2b-chain-uniform`, ``decimals_fallback_missing``, `F2b-cg-wrong`, `F2b-protocol-missing-only`) retain decoder-ring naming pending a follow-up rename. They sit under the renamed `chain_contract_identity_missing` umbrella; the [Legacy label mapping](#legacy-label-mapping) at the top of this doc indexes them for search-discoverability. Renaming was deferred because the sub-labels arrived in main (PR #4924) after the original rename sweep was scoped, and each sub-label needs a durable name chosen for its semantic effect — out of scope here.

#### F2b-chain-uniform — chain-wide decimals override missing (Tier 1)

- **Seed file:** `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv` (column: `enforced_token_decimals`)
- **When this applies:** the chain's token-decimals convention deviates from ERC20's 18-default UNIFORMLY across the chain's token universe, and the chain's row lacks an `enforced_token_decimals` override. Every token on the chain shows the same magnitude error in `amount_native`.
- **Why:** Tier 1 (`c.enforced_token_decimals`) is the chain-wide entry in the waterfall. Without it, Tier 2 / Tier 3 must carry every token individually — N seed-adds where N = the chain's token count, instead of one chain-level entry.
- **Fix shape.** Edit `enforced_token_decimals` for the chain row in `chains_seed.csv`. Re-seed; SCD2 silver regenerates; the chains medallion propagates the new value into `gold_chains_metadata.enforced_token_decimals` joined by the pricing view on `artemis_chain_id`.
- **Worked example.** No current chain in production is using this tier (see open design question (b) in the architecture doc — "is Tier 1 earning its place"); the tier is pre-positioned for non-EVM chain rollouts whose decimals conventions deviate from ERC20 uniformly.

#### `decimals_fallback_missing` — token is CG-absent; Tier 2 + 3 both empty (preferred Tier 3 fix)

- **Seed files (two options, preferred Tier 3):**
  - **Preferred — Tier 3:** `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv` (backstop path — adds the contract to Artemis's own canonical taxonomy with full token-level metadata; `pc_token.decimals` populates and rescues `amount_native`).
  - **Alternative — Tier 2 ADD:** `nextgen_dbt/models/dimensions/coingecko/token_contracts/seeds/dim_chain_contract_addresses_seed.csv` (teaches CG-side about the token; `cm.decimals` populates via the canonical view). Only chooses this path if the analyst wants CG-side to see the token (e.g., to unlock future CG-emitted pricing observations when / if CG adds the token). Tier 3 is the safer default — pricing data does not materialize until CG itself emits, so Tier 2 ADD does not actually unlock pricing unless CG eventually picks up the token.
- **When this applies:** the token is NOT tracked by CoinGecko — `gold_coingecko_token_contracts` returns zero rows for the `(chain, contract_address)` tuple. Tier 1 and Tier 2 both return NULL; the decimals waterfall collapses unless Tier 3's `pc_token.decimals` backstop fires.
- **Why:** the post-#4906 decimals waterfall introduced `pc_token.decimals` precisely as the rescue for CG-absent tokens. Without a `protocol_contracts_seed.csv` row, Tier 3 is NULL → `pow(10, NULL) = NULL` → `amount_native = NULL` → `amount_usd = NULL` → cube aggregates contribute zero.
- **Worked example.** M-token (`0x866a2bf4e572cbcf37d5071a7a58503bfb36be1b`) — CG-absent stablecoin; pre-fix `transfer_volume_usd_scrubbed` collapses to ~0; post-fix (seed row added with full token-level metadata including `decimals=6`, `asset_class='stablecoin'`, `peg_currency='USD'`, `symbol='M'`) the cube populates correctly.
- **Meta-pattern: all token-level metadata absences share the Tier-3 fix shape.** Decimals is the most catastrophic missing field (zeroes the whole row); other token-level metadata absences degrade in different ways but share the same root + fix:
  - **Missing `asset_class`** → cube's `WHERE token_asset_class = 'stablecoin'` cheat filter excludes the contract → contract absent from cube output entirely.
  - **Missing `peg_currency`** → downstream peg-deviation views read NULL → contract drops out of peg-coverage surfaces.
  - **Missing `symbol`** → display layer renders the contract by address only; some consumer filters on `token_symbol IS NOT NULL` exclude it.
  - **Missing `protocol_code`** → protocol-attributed dashboards (TVL by issuer, supply by issuer) drop the contract from the issuer's rollup.
  - The recommendation when authoring an `decimals_fallback_missing` fix is to add the FULL row (every token-level metadata column), not just the decimals column — adjacent gaps close in the same PR for free.

#### F2b-cg-wrong — CG mis-classifies the token (Tier 2 OVERRIDE)

- **Seed file:** `nextgen_dbt/models/dimensions/coingecko/token_contracts/seeds/coingecko_canonical_overrides_seed.csv`
- **When this applies:** CoinGecko emits a row for the `(chain, contract_address)` tuple, but with the wrong `coingecko_token_id` (wrapped variants tagged as the underlying asset, etc.). Same gap pattern + same fix as `cg_override_missing`; F2b-cg-wrong is the tier-aware name for the gap signature.
- **Why:** the override seed applies at the canonical view layer (`vw_coingecko_token_contracts_canonical`), pinning the correct `coingecko_token_id` for the tuple regardless of CG's API-emitted default. Tier 2 `cm.decimals` then resolves correctly through the corrected coin_id.
- **Fix shape.** Add one row to `coingecko_canonical_overrides_seed.csv` with the canonical `coingecko_token_id`, `reason`, `added_by`, `added_at`. View-layer override fires on the next pipeline tick.
- **Worked example.** Wrapped-apecoin → apecoin (canonical wrapped-variant routing; see `cg_override_missing` above for the same pattern under the legacy umbrella name).
- **Naming note.** `cg_override_missing` and F2b-cg-wrong describe the same gap. The duplication exists because `cg_override_missing` (formerly F2a) was the pre-#4906 label and F2b-cg-wrong is the post-#4906 tier-driven label. Both labels remain in active docs for cross-compatibility; future iterations may consolidate the two.

#### F2b-protocol-missing-only — token has CG canonical but is missing from Artemis taxonomy (Tier 3 ADD)

- **Seed file:** `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`
- **When this applies:** the token IS tracked by CoinGecko (Tier 2 `cm.decimals` resolves correctly), but the contract is missing from `gold_protocol_contracts`. Symptom is usually NOT zero-collapse (pricing works) but rather contract-absence from `asset_class`-gated cubes or issuer-attribution rollups.
- **Why:** Tier 3 doubles as Artemis's own canonical taxonomy. Even when Tiers 1 + 2 cover decimals correctly, the cube's `WHERE token_asset_class = 'stablecoin'` cheat filter requires the contract to exist in `gold_protocol_contracts` with the right `asset_class`. Same applies to peg-currency, issuer-attribution, etc.
- **Fix shape.** Same as `decimals_fallback_missing`: add the full token-level metadata row to `protocol_contracts_seed.csv`. The decimals column ends up redundant (Tier 2 already has it), but the other columns (`asset_class`, `peg_currency`, `symbol`, `protocol_code`, `contract_type`) close the gap.
- **Worked example.** A CG-priced token (Tier 2 resolves) that's absent from the stablecoin-cube output because `gold_protocol_contracts` doesn't yet classify it as a stablecoin.

### Sub-flavor — `issuer_relationship_missing` (over-count)

- **Seed file:** `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_token_relationships_seed.csv`
- **Symptom:** Nextgen over-counts vs legacy because legacy implicitly excludes the un-released supply via the vendor source's stablecoin-contracts list.
- **Why:** Without a `token_issuer_held` (or equivalent) row mapping the treasury/issuer address to the contract, the NOT EXISTS anti-join can't fire → un-released treasury balance counted as circulating → supply over-states.
- **Worked example.** XAUt/eth — `supply_usd_scrubbed = $3.23B` vs legacy `$2.71B` (+16.2%) because the Tether treasury address held ~$535M of un-released XAUt. Fix: one crosswalk row to `protocol_contracts_token_relationships_seed.csv` mapping `0x5754…` (Tether treasury) to the XAUt contract as `token_issuer_held`. Post-fix nextgen drops to ~$2.71B → diff ~0% → PASS. **Shipped: [#4877](https://github.com/Artemis-xyz/dbt/pull/4877).**

**Examples sharing `seed_coverage_gap` shape** (representative; not exhaustive):

| Token | Delta | Sub-flavor | Tier | Seed file |
|---|---:|---|---|---|
| XAUt/eth | +16.2% supply | `issuer_relationship_missing` | — | `protocol_contracts_token_relationships_seed.csv` |
| ANGLE_USD/eth | -100% transfer | `chain_contract_identity_missing` / `decimals_fallback_missing` (Tier 2 ADD variant) | Tier 2 | `dim_chain_contract_addresses_seed.csv` |
| M/eth | -100% transfer | `chain_contract_identity_missing` / `decimals_fallback_missing` (Tier 3 preferred) | Tier 3 | `protocol_contracts_seed.csv` |
| Wrapped-apecoin (illustrative) | drift | `cg_override_missing` / F2b-cg-wrong | Tier 2 OVERRIDE | `coingecko_canonical_overrides_seed.csv` |
| USD3/eth | -89.8% supply | `chain_contract_identity_missing` / F2b-* (TBD) | per investigation | per investigation |

Both ANGLE_USD and M produce the same surface-level symptom (USD aggregate collapses to ~0) but route to different seeds. ANGLE_USD is CG-tracked but with the chain-contract alignment missing on the CG side (Tier 2 ADD path closes it). M is CG-absent entirely (Tier 3 backstop is the only available rescue post-#4906). The `gold_coingecko_token_contracts` query is the disambiguation lever.

**Fix shape.** Per-token (or per-chain for F2b-chain-uniform) seed-add mirroring the sub-flavor precedent. Each sub-classification has its own seed file + canonical row shape; PR [#4877](https://github.com/Artemis-xyz/dbt/pull/4877) is the `issuer_relationship_missing` precedent; PR [#4906](https://github.com/Artemis-xyz/dbt/pull/4906) is the precedent for the `pc_token.decimals` waterfall fallback that `decimals_fallback_missing` (Tier 3 path) exploits.

**Diagnostic procedure.**

1. Identify the direction:
   - Nextgen ≈ 0, legacy populated → `cg_override_missing` or one of the `chain_contract_identity_missing` subtypes (pricing-side collapse).
   - Nextgen > legacy without the `legacy_narrower_filter` three-tier raw-pool shape → `issuer_relationship_missing`.
2. For nextgen ≈ 0 — walk the three-tier decimals waterfall:
   - **Chain-wide check (Tier 1).** Does every token on the affected chain show the same magnitude error? `SELECT chain, vm_type, enforced_token_decimals FROM GOLD.PROTOCOLS_METADATA.CHAINS_METADATA WHERE chain = '<chain>' AND is_current = TRUE`. If chain-wide and `enforced_token_decimals` is NULL → F2b-chain-uniform. Fix in `chains_seed.csv`.
   - **CG-trackedness check (Tier 2 vs Tier 3 boundary).** `SELECT chain, contract_address, coingecko_token_id FROM GOLD.PROTOCOLS_METADATA.GOLD_COINGECKO_TOKEN_CONTRACTS WHERE LOWER(contract_address) = LOWER('<addr>') AND chain = '<chain>'`. Zero rows → CG-absent → `decimals_fallback_missing`. Preferred fix: `protocol_contracts_seed.csv` (Tier 3 backstop with full token-level metadata). Alternative: `dim_chain_contract_addresses_seed.csv` (Tier 2 ADD path — only if teaching CG-side is the goal). Rows present → continue to step 3.
   - **CG-emits-but-wrong check (Tier 2 OVERRIDE).** If CG emits a row but with the wrong `coingecko_token_id` (verify by inspecting the canonical-overrides surface and the actual on-chain token vs CG's coin_id) → F2b-cg-wrong (= `cg_override_missing`). Fix: `coingecko_canonical_overrides_seed.csv`.
   - **Protocol-taxonomy-only check (Tier 3 ADD without decimals dependency).** If CG resolves correctly (Tier 2 `cm.decimals` populates) but the contract is missing from `gold_protocol_contracts` and so excluded from `asset_class`-gated cubes or issuer rollups → F2b-protocol-missing-only. Fix: `protocol_contracts_seed.csv` (same row shape as `decimals_fallback_missing`).
3. Confirm the symptom layer by layer. For `cg_override_missing` / F2b-cg-wrong: query `vw_coingecko_daily_token_observations_by_chain` — wrong-priced observations confirm the override gap. For `decimals_fallback_missing`: query `vw_evm_token_transfers_enriched` — `amount_native` rows are NULL even though `transfer_raw_value` is populated; the decimals fallback didn't fire. For F2b-chain-uniform: chain-wide audit query against the cube grouped by `chain` confirms the chain-level pattern.
4. For `issuer_relationship_missing`: identify the treasury/issuer address via on-chain balance query against `GOLD.EVM.VW_ADDRESS_BALANCES_ENRICHED`; confirm legacy excludes it via the upstream vendor's stablecoin-contracts source.
5. Add the seed row(s) + run the slim-slice iteration runbook (`nextgen_dbt/models/metrics/CLAUDE.md`).

Full tier-by-tier intervention guidance + open design questions live in [`nextgen_architecture/seed_landscape_decimals_waterfall.md`](nextgen_architecture/seed_landscape_decimals_waterfall.md).

**Meta-dimension note.** `seed_coverage_gap` is the cleanest of the three flavors against the legacy-source dimension: regardless of whether legacy is vendor pass-through or our-compute, the fix is the same (add the missing seed row on our side). The seed-add closes the diff regardless of how legacy gets its number.

---

## Flavor — `legacy_categorical_undercounting` (structural divergence)

**Direction:** nextgen > legacy. Magnitude in the 1-20% range. **Persistent** — doesn't resolve with seed adds.

**Mental model.** Both pipelines start from the same raw transfer pool and apply different category-level filters. Legacy `_all` drops certain `labeled_transfer_type` categories (canonical example: `contract_to_contract`) on the methodology grounds that they're non-economic. Nextgen `_scrubbed` retains them per the ratified flavor design (see `nextgen_dbt/documentation/metrics/flavors/scrubbed.md`). The diff is real and both pipelines are correct given their methodology. There is no scrubbing bug to fix — this is a methodology decision to ratify, not a defect.

**Empirical signature** (USDe/eth):

- `transfer_volume_usd_scrubbed` delta vs legacy: **+18.6%**
- Decomposition of the nextgen surplus: `contract_to_contract` transfers ≈ **$117M ≈ 41% of nextgen sum**
- Cross-check: supply diff for the same contract = 0.25% PASS. Supply is downstream of the same address universe; if address-anti-join were broken, supply would also fail. Supply PASS while transfer FAIL → rules out `legacy_narrower_filter` / `seed_coverage_gap`; isolates the diff to category-shape.

**Fix shape — decision required:**

- **`tighten_scrubbed_to_legacy_categories`** — Tighten nextgen `_scrubbed` to mirror legacy's category exclusion. Add a `labeled_transfer_type NOT IN ('contract_to_contract', …)` filter to `_scrubbed` only (NOT `_raw`). Trade-off: nextgen `_scrubbed` becomes harder to extend if future legacy variants exclude different categories per token; couples the `_scrubbed` definition to legacy's exact filter set.
- **`document_methodology_delta`** — Document the methodology delta + adjust Quality Hub thresholds. Mark this flavor as "structural divergence — not a fail." Either widen the Quality Hub PASS threshold for affected metric classes or surface a third Quality Hub status (`STRUCTURAL` distinct from `FAIL` and `PASS`). Trade-off: keeps `_scrubbed` honest to the ratified definition; pushes the discipline to Quality Hub alerting.

Decision pending. Both forks remain under consideration.

**Examples sharing `legacy_categorical_undercounting` shape** (representative; not exhaustive):

| Token | Delta | Dominant sub-population | Notes |
|---|---:|---|---|
| USDe/eth | +18.6% transfer | `contract_to_contract` = ~41% of nextgen sum | supply diff 0.25% PASS confirms `legacy_categorical_undercounting` |

(Expand as more tokens with this signature surface.)

**Diagnostic procedure.**

1. Confirm direction (nextgen > legacy by 1-20%).
2. Decompose by `labeled_transfer_type` — query `agg_daily_evm_token_metrics_symbol_transfer_type` for the contract on a representative date.
3. If a single transfer-type category accounts for ≥30% of the delta and that category is `contract_to_contract` / similar non-wallet category, this is `legacy_categorical_undercounting`.
4. Cross-check supply diff for the same contract on the same date. Supply PASS + transfer FAIL is the `legacy_categorical_undercounting` fingerprint; rules out `legacy_narrower_filter` (which would also fail supply) and `seed_coverage_gap` (which would zero-out, not over-shoot by 1-20%).

**Meta-dimension note.** `legacy_categorical_undercounting` against the legacy-source dimension reframes the decision sharply. When `legacy_source = vendor_pass_through`, `tighten_scrubbed_to_legacy_categories` becomes "match the vendor's category exclusions in nextgen `_scrubbed`" — which couples our product semantic to a vendor's opaque methodology. `document_methodology_delta` becomes "document that nextgen's `_scrubbed` is honest to its own ratified definition and the vendor's number is methodology-opaque." When `legacy_source = our_compute`, `tighten_scrubbed_to_legacy_categories` is a clean filter-tighten against our own legacy methodology and `document_methodology_delta` is purely a Quality Hub threshold discipline question. The vendor-pass-through case is materially more in favor of `document_methodology_delta`.

---

## Adjacent categories — distinct shapes filed alongside the flavor taxonomy

These don't fit the per-token, seed-or-filter fix flavor pattern. They share the Quality Hub triage surface and are filed here so triage routing recognizes them as separate dispatches with separate fix paths.

### `pricing_feed_daily_lag`

**Tracking:** [#4875](https://github.com/Artemis-xyz/dbt/issues/4875) (`data-alert` label).

**Shape:** Universal, time-of-day-progressive. Today's `supply_usd_*` and `transfer_volume_usd_*` for ALL ETH-chain tokens under-state by ~21% (varies by time of day). `supply_native_*` is stable — the on-chain quantity is intact; the USD layer is partial.

**Signature.** Same magnitude pattern surfaces across tokens with very different price levels (gold-backed XAUt at ~$4,500/oz collapses to ~$3,592/oz implied; USD-pegged USDT collapses from $1.0000 to $0.548 implied). The universality across price scale confirms the pattern is not token-specific scrubbing or seed coverage — it's a pricing-layer issue.

**Root cause hypothesis (per #4875):** CoinGecko price observations for the current day haven't fully landed at cube materialization time. The pricing path (`vw_coingecko_daily_token_observations_by_chain` → cube LEFT JOIN) returns partial or NULL prices for some observation windows → cube aggregations under-state.

**Why this matters for Quality Hub triage:** Every current-date Quality Hub FAIL verdict for USD-denominated metrics on ETH-chain tokens is suspect until `pricing_feed_daily_lag` is mitigated. Triage should defer or filter current-date Quality Hub supply/transfer-USD-fail rows until T+1 to avoid systemic false-positives that masquerade as one of the per-token flavors.

**Distinct from per-token flavors** because:
- Universal across tokens, not per-token.
- Time-bounded (current date only, recurring daily), not a structural artifact.
- Native columns unaffected (rules out address-balance pipeline shape).
- No seed-add exists — this is a pricing-feed timing/ingestion issue, not a dim coverage issue.

**Fix paths under consideration (per #4875):** document as known T+1 lag and suppress current-date Quality Hub verdicts via a `block_date < current_date` filter; or fix the feed/ingestion timing.

### `tokenholder_dust_filter_artifact` (legacy storage artifact)

**Shape:** Legacy holder-count metrics for stablecoins apply an implicit ≥$0.01 USD dust threshold. The threshold is NOT an intentional product semantic — it's a storage-precision artifact from USD-cent integer storage in the upstream vendor source. Nextgen's any-positive-balance counterpart counts dust holders, producing a structurally larger count.

**Direction:** legacy < nextgen for `holder_count` / tokenholder metrics. Magnitude varies by token activity (~5-20% typical).

**Recommendation:** Adopt **nextgen any-positive-balance** as the canonical product semantic. The legacy threshold is accidental, not load-bearing. Document the choice in Quality Hub so the diff is reported as "nextgen is the source of truth here" rather than as a FAIL.

**Distinct from per-token flavors** because:
- The "fix" is a canonical-semantic ratify, not a seed-add or filter-tighten.
- Direction is structural and metric-class-specific (`holder_count`, not supply or transfer-volume).
- The cause is upstream-storage-precision, not methodology or coverage.

**Meta-dimension note.** `tokenholder_dust_filter_artifact` only exists because `legacy_source = vendor_pass_through` for the affected ETH stablecoins — the storage-precision artifact is the vendor's storage, not ours. If `legacy_source` were `our_compute`, the dust threshold would be a deliberate filter we wrote and could trivially change. The vendor-pass-through framing is what makes "adopt nextgen as canonical" the right answer rather than "fix legacy."

### `dau_cube_source_mismatch` (RESOLVED)

**Status:** RESOLVED. `vw_comparison_stablecoin_dau.sql` now reads from the `agg_daily_evm_token_address_metrics` cube directly (verified at lines 93 and 108 of the current view).

**Original shape:** The Quality Hub DAU comparison view used to derive from `vw_evm_token_transfers_labeled` (the labeled view) rather than from the supported `agg_daily_evm_token_address_metrics` cube. The cube is the ratified nextgen source-of-truth for DAU; the labeled-view-derived comparison drifted because the cube applies the `_scrubbed` filter set (NULL/zero filter, COALESCE-to-1 pricing, mint/burn exclusion for the DAU metric class) that the labeled view does not.

**Fix shipped.** Comparison view re-pointed at the address_metrics cube — pure view migration, no cube logic changes.

**Distinct from per-token flavors** because:
- The fix is a comparison-view re-point, not a seed-add or filter-tighten.
- The cube logic is correct; the Quality Hub plumbing is wrong.

**Meta-dimension note.** `dau_cube_source_mismatch` is internal to nextgen's Quality Hub plumbing — the legacy-source dimension is not in play here.

---

## Meta-dimension — legacy source provenance

The legacy number we diff against in Quality Hub was not always computed by our own pipeline. For many ETH stablecoin contracts, legacy address-balance data is accepted from an upstream vendor (Flipside-state-based balances per PR [#4559](https://github.com/Artemis-xyz/dbt/pull/4559) framing) rather than rebuilt from our own credit/debit ledger. This is a meta-dimension that intersects every per-token flavor and shifts the available fix paths.

### Definition

| Value | Meaning |
|---|---|
| `our_compute` | Legacy number is produced by an Artemis-owned transformation pipeline (raw sources → silver → fact tables). We control filter set, exclusion lists, and methodology end-to-end. |
| `vendor_pass_through` | Legacy number is accepted from an upstream vendor (e.g., Flipside state-based balances), with at most thin Artemis-side aggregation. Vendor controls methodology — we observe but do not author the filter set. |

### Implications by axis

| Implication | `our_compute` | `vendor_pass_through` |
|---|---|---|
| **Methodology transparency** | High — every filter, exclusion, and aggregation is in our codebase. | Low — vendor's methodology is opaque from our perspective; we observe outputs, not rules. |
| **Direct-fix availability** | We can modify legacy filters/methodology. | We cannot — the legacy semantic is the vendor's product. |
| **Interpretation of a diff** | "Our scrubbed methodology vs our `_all` methodology" — both are our work. | "Our compute vs vendor methodology" — not "our compute vs ground truth." |
| **Available fix shapes** | Tighten/loosen either side; pick the canonical semantic. | (a) Match vendor methodology in nextgen; (b) Document divergence as expected; (c) Replace vendor pass-through with our own legacy compute over time. |

### How this intersects each flavor

| Flavor | When `legacy_source = our_compute` | When `legacy_source = vendor_pass_through` |
|---|---|---|
| **`legacy_narrower_filter`** | We can choose to mirror legacy's narrowing in nextgen, OR widen legacy to match nextgen, OR document the asymmetry. | Only choice: mirror vendor's narrowing in nextgen via crosswalk seed rows. The vendor's exclusion set is the target shape; we infer it from address diffs. |
| **`seed_coverage_gap`** | Fix nextgen seed → diff closes. Same fix regardless of legacy source. | Same — add the missing seed row on our side. The vendor's coverage is what we're aligning to, but the fix is on our pipeline. |
| **`legacy_categorical_undercounting`** | `tighten_scrubbed_to_legacy_categories` means tightening to our own legacy `_all` filter — methodology we control. `document_methodology_delta` is purely a Quality Hub threshold discipline question. | `tighten_scrubbed_to_legacy_categories` means coupling `_scrubbed` to a vendor's opaque category exclusions — strongly disprefers that path. `document_methodology_delta` becomes "our product semantic is honest; vendor's methodology is methodology-opaque" — strongly prefers that path. |

### How to identify legacy source for a given metric/token

1. Check the source SQL for the legacy fact backing the Quality Hub comparison view. For ETH stablecoin balances, this is typically `fact_ethereum_stablecoin_balances` (or its predecessor). Inspect upstream `FROM` clauses.
2. If the upstream lineage terminates at a Flipside / vendor-provided table (e.g., `FLIPSIDE.ETHEREUM.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS`) without an in-warehouse compute layer recomputing balances, this is `vendor_pass_through`.
3. If the upstream lineage terminates at our own credit/debit ledger (e.g., `RAW.ETHEREUM.TRANSFERS` → `fact_ethereum_address_balances` derived via cumulative-sum window functions), this is `our_compute`.

Cross-reference: PR [#4559](https://github.com/Artemis-xyz/dbt/pull/4559) explicitly contrasts the two paths for ETH stablecoin balances and is the canonical reference for the dimension.

### What this means for Quality Hub triage doc/skill design

When triaging a per-token Quality Hub FAIL, capture the meta-dimension alongside the flavor classification:

```
verdict: legacy_narrower_filter
legacy_source: vendor_pass_through
fix_path: mirror vendor exclusions via crosswalk seed-add (no direct-fix option)
```

vs.

```
verdict: legacy_categorical_undercounting
legacy_source: our_compute
fix_path: tighten_scrubbed_to_legacy_categories or document_methodology_delta (decision pending)
```

The classification of the meta-dimension changes the conversation about the two `legacy_categorical_undercounting` forks and changes whether "fix legacy" is even on the table.

---

## How triage routes between flavors and adjacent categories

A new Quality Hub FAIL entry routes through this decision tree:

> **`F2b-*` terminals are deferred.** The leaves under the `chain_contract_identity_missing` umbrella (`F2b-chain-uniform`, ``decimals_fallback_missing``, `F2b-cg-wrong`, `F2b-protocol-missing-only`) still appear by their decoder-ring names below — same naming-sweep deferral as the sub-flavor section. They route via the gap-signature columns the sub-flavor section defines.

1. **Is this a USD-denominated metric on the current date, with `supply_native` PASS?** → `pricing_feed_daily_lag`. Defer to T+1.
2. **Is this a `holder_count` / tokenholder metric with a structural ~5-20% delta?** → `tokenholder_dust_filter_artifact`. Adopt nextgen canonical.
3. **Is this a DAU metric where the comparison view derives from the labeled view rather than the address_metrics cube?** → `dau_cube_source_mismatch`. Re-point view.
4. **For supply / transfer-volume per-token entries** — diagnose by direction + magnitude:
   - **Nextgen ≈ 0 for ALL tokens on a chain** → F2b-chain-uniform (Tier 1, under the `chain_contract_identity_missing` umbrella). Set `enforced_token_decimals` on the chain's row in `chains_seed.csv`.
   - **Nextgen ≈ 0, legacy populated, per-token** → `cg_override_missing` or one of the `chain_contract_identity_missing` subtypes. Walk the decimals waterfall:
     - **CG returns zero rows for the tuple → CG-absent** → `decimals_fallback_missing`. **Preferred (Tier 3):** add the full token-level metadata row to `protocol_contracts_seed.csv` — `pc_token.decimals` waterfall closes the gap AND adjacent Artemis-taxonomy gaps (asset_class, peg_currency, protocol_code) close for free in the same row. **Alternative (Tier 2 ADD):** `dim_chain_contract_addresses_seed.csv` — only if teaching CG-side is the explicit goal.
     - **CG returns a row but with the wrong `coingecko_token_id`** → F2b-cg-wrong (= `cg_override_missing`). Add row to `coingecko_canonical_overrides_seed.csv`.
     - **CG returns the correct `coingecko_token_id` but the contract is excluded from `asset_class`-gated cubes** → F2b-protocol-missing-only. Add row to `protocol_contracts_seed.csv`.
   - **Three-tier shape: raw pool > nextgen scrubbed > legacy** → `legacy_narrower_filter`. Add crosswalk row to `protocol_contracts_token_relationships_seed.csv`.
   - **Nextgen > legacy with raw pool tight against nextgen** → `issuer_relationship_missing` (token-issuer relationship missing). Add issuer crosswalk row.
   - **Nextgen > legacy by 1-20%, supply PASS, transfer FAIL** → `legacy_categorical_undercounting`. Decompose by `labeled_transfer_type`; ratify `tighten_scrubbed_to_legacy_categories` vs `document_methodology_delta`.
5. **In every case**: capture `legacy_source` (`our_compute` vs `vendor_pass_through`) for the affected metric. Routes the conversation about available fix paths and the realism of "fix legacy."

---

## Cross-references

- Slim-slice iteration runbook (single-contract slice for `legacy_narrower_filter` / `seed_coverage_gap` fix iteration; 15-20 min loop): `nextgen_dbt/models/metrics/CLAUDE.md`
- Chain-wide catch-up (when `legacy_categorical_undercounting` ratifies into a global filter change, regenerates the surface): `nextgen_dbt/models/metrics/CLAUDE.md` Phase 1 + Phase 2
- Flavor design (`_raw` + `_scrubbed`) — load-bearing for `tighten_scrubbed_to_legacy_categories` scoping: `nextgen_dbt/documentation/metrics/flavors/README.md`
- `_scrubbed` definition (the column `tighten_scrubbed_to_legacy_categories` would tighten): `nextgen_dbt/documentation/metrics/flavors/scrubbed.md`
- Dim editing patterns: `nextgen_dbt/models/dimensions/CLAUDE.md` (SCD2 retire-flag pattern)
- `relationship_type` vocabulary used in `legacy_narrower_filter` and `issuer_relationship_missing` fixes: `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md`
- Quality Hub SSOT cube: `nextgen_dbt/models/quality_hub/comparison/agg_comparison_chain_contract_date.sql`
- `issuer_relationship_missing` shipped precedent: PR [#4877](https://github.com/Artemis-xyz/dbt/pull/4877) (XAUt Tether treasury crosswalk)
- `decimals_fallback_missing` (Tier 3 backstop) waterfall precedent: PR [#4906](https://github.com/Artemis-xyz/dbt/pull/4906) (introduced `pc_token.decimals` as third fallback in the pricing-surface decimals waterfall)
- Three-tier decimals waterfall + four-seed landscape + intervention guidance + open design questions: [`nextgen_architecture/seed_landscape_decimals_waterfall.md`](nextgen_architecture/seed_landscape_decimals_waterfall.md)
- `pricing_feed_daily_lag` tracking: Issue [#4875](https://github.com/Artemis-xyz/dbt/issues/4875)
- Meta-dimension canonical reference: PR [#4559](https://github.com/Artemis-xyz/dbt/pull/4559) (Flipside-state vs Artemis credit/debit framing)
- `reserve_address_exclusion` umbrella (`treasury / bridge / peg_stability_mechanism / premint`) + `reserve_balance_zeroing` mechanism: `nextgen_dbt/documentation/metrics/flavors/scrubbed.md`
- Skill phase doc using this taxonomy at classifier-time: `.claude/skills/investigate-metric-parity/phases/semantic-classifier.md` (seed-file landscape + decimals-waterfall awareness)
- Skill decision-tree dim-row terminal: `.claude/skills/investigate-metric-parity/decision-tree.md` Sub-step e.2 (the four-seed routing table)

---

## Maintenance

When a new Quality Hub FAIL pattern surfaces that doesn't fit the existing taxonomy:

1. First confirm it's not a sub-flavor of `legacy_narrower_filter` / `seed_coverage_gap` / `legacy_categorical_undercounting` — most new entries will be (most fixes are seed-adds).
2. If it's genuinely distinct, add a new flavor or adjacent-category section here with: direction, magnitude range, root cause, fix shape, worked example, diagnostic procedure, meta-dimension interaction. Use a durably descriptive name (semantic effect or explicit category — NOT an internal decoder-ring code).
3. Update the TL;DR table and the triage decision tree.
4. PR the addition. Tag as doc-only / auto-merge candidate per the metrics-docs merge policy.

When a flavor's status changes (e.g., `legacy_categorical_undercounting` ratifies between `tighten_scrubbed_to_legacy_categories` and `document_methodology_delta`, `pricing_feed_daily_lag` is fixed at the feed layer, `tokenholder_dust_filter_artifact`'s canonical-semantic ratify ships): update the relevant section + cross-link the ratifying PR/issue in the cross-references list.
