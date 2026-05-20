# Quality Hub Failure-Stack — Flavor Taxonomy

**Status:** Living taxonomy. As of first publication captures three per-token flavors, three adjacent categories that share triage surface but distinct fix shapes, and one meta-dimension (legacy source provenance) that intersects every flavor.
**Audience:** Engineers triaging Quality Hub FAIL entries; skill development for Quality Hub triage automation; future Quality Hub cube buildouts that need to reason about expected vs unexpected divergence shapes.
**Scope:** Categorizes per-token Quality Hub FAIL patterns on `agg_comparison_chain_contract_date` and the underlying `vw_comparison_*` surfaces. Each flavor has a distinct root cause, distinct fix shape, and distinct mitigation discipline.

---

## TL;DR

| ID | Flavor | Direction | Magnitude band | Root cause | Fix shape |
|---|---|---|---|---|---|
| **F1** | Legacy address-balance pipeline narrower | nextgen > legacy | +50% to +99% | Legacy's curated holder universe excludes addresses nextgen captures from the raw on-chain pool | Crosswalk seed entry to mark divergent addresses as non-circulating |
| **F2** | Nextgen seed coverage gap | either direction | -100% to +16% | Missing rows in dim/seed files; nextgen can't reproduce identity / exclusion semantics legacy gets implicitly | Per-token seed-add to the appropriate seed (varies by sub-flavor) |
| **F3** | Legacy categorical under-counting | nextgen > legacy | +1% to +20% (structural) | Legacy's `_all` filter set excludes transfer categories nextgen `_scrubbed` retains (e.g., contract-to-contract) | Decision: tighten `_scrubbed` (Fork A) or document delta + adjust Quality Hub thresholds (Fork B) |

**Three adjacent categories** — share Quality Hub triage surface but distinct shape (separate sections below):

| ID | Category | Why distinct |
|---|---|---|
| **A1** | Pricing-feed daily lag | Universal across all USD-denominated metrics on the current date; not a per-token signature; native columns unaffected |
| **A2** | Tokenholder dust filter | Legacy threshold is an accidental USD-cent storage precision artifact, not intentional product semantic; affects holder_count metric class only |
| **A3** | DAU cube source mismatch | Quality Hub comparison view derives from labeled view instead of the address_metrics cube; pure plumbing fix |

**Meta-dimension that intersects every flavor:** `legacy_source ∈ {our_compute, vendor_pass_through}`. Whether the legacy number we're diffing against was computed inside our pipeline (Flipside-staged but transformed in-warehouse) or accepted directly from an upstream vendor changes the available fix paths. See [§Meta-dimension](#meta-dimension--legacy-source-provenance) below.

---

## Flavor 1 — Legacy address-balance pipeline narrower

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

1. Confirm the three-tier shape: raw pool > nextgen scrubbed > legacy. The three-tier structure rules out F2 and F3 cleanly.
2. Diff the address sets between nextgen scrubbed and legacy; identify the divergent addresses.
3. Classify each divergent address into a `relationship_type` value.
4. Add seed rows + run the slim-slice iteration runbook (`nextgen_dbt/models/metrics/CLAUDE.md`).

**Meta-dimension note.** When `legacy_source = vendor_pass_through` (e.g., Flipside-state-based ETH stablecoin balances), F1's "legacy narrower" is really "vendor narrower" — our fix shape is "match the vendor's exclusion set by adding crosswalk rows on our side." We cannot directly fix legacy because we don't control the vendor pipeline.

---

## Flavor 2 — Nextgen seed coverage gap

**Direction:** Either, depending on which seed is missing. Nextgen ≈ 0 (legacy way higher) when the missing seed is identity/pricing-related; nextgen > legacy when the missing seed is an exclusion crosswalk that legacy implicitly applies.

**Mental model.** Legacy's pipeline (often vendor-sourced) implicitly resolves identity, pricing, and exclusions via the vendor's curated stablecoin-contracts list. Nextgen rebuilds the same identity/exclusion semantics via dim seeds. When a seed row is missing, nextgen's downstream views either fail to resolve pricing (→ `supply_usd ≈ 0`) or fail to exclude the right addresses (→ over-counts).

### Sub-flavor F2a — Canonical override missing (pricing collapse)

- **Seed file:** `nextgen_dbt/models/dimensions/coingecko/token_contracts/seeds/coingecko_canonical_overrides_seed.csv`
- **Symptom:** Nextgen `_scrubbed ≈ 0` (or near-zero) for the contract; legacy fully populated.
- **Why:** Nextgen can't resolve the CG `coin_id` for the contract → `vw_coingecko_daily_token_observations_by_chain` returns no price → `supply_usd_scrubbed = balance_native × NULL` collapses to zero (or near-zero under the COALESCE-to-1 path).
- **Worked example.** M/eth — `transfer_volume_usd_scrubbed` collapses to ~$0 while legacy retains coverage.

### Sub-flavor F2b — Chain-contract identity row missing

- **Seed file:** `nextgen_dbt/models/dimensions/coingecko/token_contracts/seeds/dim_chain_contract_addresses_seed.csv`
- **Symptom:** Same as F2a — supply / transfer collapses to zero.
- **Why:** The `(chain, contract_address)` tuple doesn't resolve to a known CG `coin_id` → no pricing observations → downstream USD aggregations zero out.
- **Worked example.** ANGLE_USD/eth — `transfer_volume_usd_scrubbed ≈ -100%` vs legacy.

### Sub-flavor F2c — Token-issuer relationship missing (over-count)

- **Seed file:** `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_token_relationships_seed.csv`
- **Symptom:** Nextgen over-counts vs legacy because legacy implicitly excludes the un-released supply via the vendor source's stablecoin-contracts list.
- **Why:** Without a `token_issuer_held` (or equivalent) row mapping the treasury/issuer address to the contract, the NOT EXISTS anti-join can't fire → un-released treasury balance counted as circulating → supply over-states.
- **Worked example.** XAUt/eth — `supply_usd_scrubbed = $3.23B` vs legacy `$2.71B` (+16.2%) because the Tether treasury address held ~$535M of un-released XAUt. Fix: one crosswalk row to `protocol_contracts_token_relationships_seed.csv` mapping `0x5754…` (Tether treasury) to the XAUt contract as `token_issuer_held`. Post-fix nextgen drops to ~$2.71B → diff ~0% → PASS. **Shipped: [#4877](https://github.com/Artemis-xyz/dbt/pull/4877).**

**Examples sharing F2 shape** (representative; not exhaustive):

| Token | Delta | Sub-flavor | Seed file |
|---|---:|---|---|
| XAUt/eth | +16.2% supply | F2c | `protocol_contracts_token_relationships_seed.csv` |
| M/eth | -100% transfer | F2a | `coingecko_canonical_overrides_seed.csv` |
| ANGLE_USD/eth | -100% transfer | F2b | `dim_chain_contract_addresses_seed.csv` |
| USD3/eth | -89.8% supply | F2a or F2b (TBD) | per investigation |

**Fix shape.** Per-token seed-add mirroring the sub-flavor precedent. Each sub-flavor has its own seed file + its own canonical row shape; PR [#4877](https://github.com/Artemis-xyz/dbt/pull/4877) is the F2c precedent. For F2a / F2b, the row shape follows the existing seed's column convention.

**Diagnostic procedure.**

1. Identify the direction: nextgen ≈ 0 → F2a / F2b. Nextgen > legacy without the F1 three-tier raw-pool shape → F2c.
2. Check the relevant seed file for an entry on the `(chain, contract_address)` tuple.
3. For F2a / F2b: confirm by querying `vw_coingecko_daily_token_observations_by_chain` for the contract — empty/NULL price observations confirm the pricing gap.
4. For F2c: identify the treasury/issuer address via on-chain balance query against `GOLD.EVM.VW_ADDRESS_BALANCES_ENRICHED`; confirm legacy excludes it via the upstream vendor's stablecoin-contracts source.
5. Add the seed row + run the slim-slice iteration runbook (`nextgen_dbt/models/metrics/CLAUDE.md`).

**Meta-dimension note.** F2 is the cleanest of the three flavors against the legacy-source dimension: regardless of whether legacy is vendor pass-through or our-compute, the fix is the same (add the missing seed row on our side). The seed-add closes the diff regardless of how legacy gets its number.

---

## Flavor 3 — Legacy categorical under-counting (structural divergence)

**Direction:** nextgen > legacy. Magnitude in the 1-20% range. **Persistent** — doesn't resolve with seed adds.

**Mental model.** Both pipelines start from the same raw transfer pool and apply different category-level filters. Legacy `_all` drops certain `labeled_transfer_type` categories (canonical example: `contract_to_contract`) on the methodology grounds that they're non-economic. Nextgen `_scrubbed` retains them per the ratified flavor design (see `nextgen_dbt/documentation/metrics/flavors/scrubbed.md`). The diff is real and both pipelines are correct given their methodology. There is no scrubbing bug to fix — this is a methodology decision to ratify, not a defect.

**Empirical signature** (USDe/eth):

- `transfer_volume_usd_scrubbed` delta vs legacy: **+18.6%**
- Decomposition of the nextgen surplus: `contract_to_contract` transfers ≈ **$117M ≈ 41% of nextgen sum**
- Cross-check: supply diff for the same contract = 0.25% PASS. Supply is downstream of the same address universe; if address-anti-join were broken, supply would also fail. Supply PASS while transfer FAIL → rules out F1 / F2; isolates the diff to category-shape.

**Fix shape — decision required:**

- **Fork A — Tighten nextgen `_scrubbed`** to mirror legacy's category exclusion. Add a `labeled_transfer_type NOT IN ('contract_to_contract', …)` filter to `_scrubbed` only (NOT `_raw`). Trade-off: nextgen `_scrubbed` becomes harder to extend if future legacy variants exclude different categories per token; couples the `_scrubbed` definition to legacy's exact filter set.
- **Fork B — Document the methodology delta + adjust Quality Hub thresholds.** Mark this flavor as "structural divergence — not a fail." Either widen the Quality Hub PASS threshold for affected metric classes or surface a third Quality Hub status (`STRUCTURAL` distinct from `FAIL` and `PASS`). Trade-off: keeps `_scrubbed` honest to the ratified definition; pushes the discipline to Quality Hub alerting.

Decision pending. Both forks remain under consideration.

**Examples sharing F3 shape** (representative; not exhaustive):

| Token | Delta | Dominant sub-population | Notes |
|---|---:|---|---|
| USDe/eth | +18.6% transfer | `contract_to_contract` = ~41% of nextgen sum | supply diff 0.25% PASS confirms F3 |

(Expand as more tokens with this signature surface.)

**Diagnostic procedure.**

1. Confirm direction (nextgen > legacy by 1-20%).
2. Decompose by `labeled_transfer_type` — query `agg_daily_evm_token_metrics_symbol_transfer_type` for the contract on a representative date.
3. If a single transfer-type category accounts for ≥30% of the delta and that category is `contract_to_contract` / similar non-wallet category, this is F3.
4. Cross-check supply diff for the same contract on the same date. Supply PASS + transfer FAIL is the F3 fingerprint; rules out F1 (which would also fail supply) and F2 (which would zero-out, not over-shoot by 1-20%).

**Meta-dimension note.** F3 against the legacy-source dimension reframes the decision sharply. When `legacy_source = vendor_pass_through`, Fork A becomes "match the vendor's category exclusions in nextgen `_scrubbed`" — which couples our product semantic to a vendor's opaque methodology. Fork B becomes "document that nextgen's `_scrubbed` is honest to its own ratified definition and the vendor's number is methodology-opaque." When `legacy_source = our_compute`, Fork A is a clean filter-tighten against our own legacy methodology and Fork B is purely a Quality Hub threshold discipline question. The vendor-pass-through case is materially more in favor of Fork B.

---

## Adjacent categories — distinct shapes filed alongside the flavor taxonomy

These don't fit the per-token, seed-or-filter fix flavor pattern. They share the Quality Hub triage surface and are filed here so triage routing recognizes them as separate dispatches with separate fix paths.

### A1 — Pricing-feed daily lag

**Tracking:** [#4875](https://github.com/Artemis-xyz/dbt/issues/4875) (`data-alert` label).

**Shape:** Universal, time-of-day-progressive. Today's `supply_usd_*` and `transfer_volume_usd_*` for ALL ETH-chain tokens under-state by ~21% (varies by time of day). `supply_native_*` is stable — the on-chain quantity is intact; the USD layer is partial.

**Signature.** Same magnitude pattern surfaces across tokens with very different price levels (gold-backed XAUt at ~$4,500/oz collapses to ~$3,592/oz implied; USD-pegged USDT collapses from $1.0000 to $0.548 implied). The universality across price scale confirms the pattern is not token-specific scrubbing or seed coverage — it's a pricing-layer issue.

**Root cause hypothesis (per #4875):** CoinGecko price observations for the current day haven't fully landed at cube materialization time. The pricing path (`vw_coingecko_daily_token_observations_by_chain` → cube LEFT JOIN) returns partial or NULL prices for some observation windows → cube aggregations under-state.

**Why this matters for Quality Hub triage:** Every current-date Quality Hub FAIL verdict for USD-denominated metrics on ETH-chain tokens is suspect until A1 is mitigated. Triage should defer or filter current-date Quality Hub supply/transfer-USD-fail rows until T+1 to avoid systemic false-positives that masquerade as F1/F2/F3.

**Distinct from F1-F3** because:
- Universal across tokens, not per-token.
- Time-bounded (current date only, recurring daily), not a structural artifact.
- Native columns unaffected (rules out address-balance pipeline shape).
- No seed-add exists — this is a pricing-feed timing/ingestion issue, not a dim coverage issue.

**Fix paths under consideration (per #4875):** document as known T+1 lag and suppress current-date Quality Hub verdicts via a `block_date < current_date` filter; or fix the feed/ingestion timing.

### A2 — Tokenholder dust filter (legacy storage artifact)

**Shape:** Legacy holder-count metrics for stablecoins apply an implicit ≥$0.01 USD dust threshold. The threshold is NOT an intentional product semantic — it's a storage-precision artifact from USD-cent integer storage in the upstream vendor source. Nextgen's any-positive-balance counterpart counts dust holders, producing a structurally larger count.

**Direction:** legacy < nextgen for `holder_count` / tokenholder metrics. Magnitude varies by token activity (~5-20% typical).

**Recommendation:** Adopt **Option B — nextgen any-positive-balance** as the canonical product semantic. The legacy threshold is accidental, not load-bearing. Document the choice in Quality Hub so the diff is reported as "nextgen is the source of truth here" rather than as a FAIL.

**Distinct from F1-F3** because:
- The "fix" is a canonical-semantic ratify, not a seed-add or filter-tighten.
- Direction is structural and metric-class-specific (`holder_count`, not supply or transfer-volume).
- The cause is upstream-storage-precision, not methodology or coverage.

**Meta-dimension note.** A2 only exists because `legacy_source = vendor_pass_through` for the affected ETH stablecoins — the storage-precision artifact is the vendor's storage, not ours. If legacy_source were our-compute, the dust threshold would be a deliberate filter we wrote and could trivially change. The vendor-pass-through framing is what makes "adopt nextgen as canonical" the right answer rather than "fix legacy."

### A3 — DAU cube source mismatch (RESOLVED)

**Status:** RESOLVED. `vw_comparison_stablecoin_dau.sql` now reads from the `agg_daily_evm_token_address_metrics` cube directly (verified at lines 93 and 108 of the current view).

**Original shape:** The Quality Hub DAU comparison view used to derive from `vw_evm_token_transfers_labeled` (the labeled view) rather than from the supported `agg_daily_evm_token_address_metrics` cube. The cube is the ratified nextgen source-of-truth for DAU; the labeled-view-derived comparison drifted because the cube applies the `_scrubbed` filter set (NULL/zero filter, COALESCE-to-1 pricing, mint/burn exclusion for the DAU metric class) that the labeled view does not.

**Fix shipped.** Comparison view re-pointed at the address_metrics cube — pure view migration, no cube logic changes.

**Distinct from F1-F3** because:
- The fix is a comparison-view re-point, not a seed-add or filter-tighten.
- The cube logic is correct; the Quality Hub plumbing is wrong.

**Meta-dimension note.** A3 is internal to nextgen's Quality Hub plumbing — the legacy-source dimension is not in play here.

---

## Meta-dimension — legacy source provenance

The legacy number we diff against in Quality Hub was not always computed by our own pipeline. For many ETH stablecoin contracts, legacy address-balance data is accepted from an upstream vendor (Flipside-state-based balances per PR [#4559](https://github.com/Artemis-xyz/dbt/pull/4559) framing) rather than rebuilt from our own credit/debit ledger. This is a meta-dimension that intersects F1-F3 and shifts the available fix paths.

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
| **F1 (legacy narrower)** | We can choose to mirror legacy's narrowing in nextgen, OR widen legacy to match nextgen, OR document the asymmetry. | Only choice: mirror vendor's narrowing in nextgen via crosswalk seed rows. The vendor's exclusion set is the target shape; we infer it from address diffs. |
| **F2 (nextgen seed gap)** | Fix nextgen seed → diff closes. Same fix regardless of legacy source. | Same — add the missing seed row on our side. The vendor's coverage is what we're aligning to, but the fix is on our pipeline. |
| **F3 (legacy categorical)** | Fork A (tighten `_scrubbed`) means tightening to our own legacy `_all` filter — methodology we control. Fork B is purely a Quality Hub threshold discipline question. | Fork A means coupling `_scrubbed` to a vendor's opaque category exclusions — strongly disprefers Fork A. Fork B becomes "our product semantic is honest; vendor's methodology is methodology-opaque" — strongly prefers Fork B. |

### How to identify legacy source for a given metric/token

1. Check the source SQL for the legacy fact backing the Quality Hub comparison view. For ETH stablecoin balances, this is typically `fact_ethereum_stablecoin_balances` (or its predecessor). Inspect upstream `FROM` clauses.
2. If the upstream lineage terminates at a Flipside / vendor-provided table (e.g., `FLIPSIDE.ETHEREUM.EZ_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS`) without an in-warehouse compute layer recomputing balances, this is `vendor_pass_through`.
3. If the upstream lineage terminates at our own credit/debit ledger (e.g., `RAW.ETHEREUM.TRANSFERS` → `fact_ethereum_address_balances` derived via cumulative-sum window functions), this is `our_compute`.

Cross-reference: PR [#4559](https://github.com/Artemis-xyz/dbt/pull/4559) explicitly contrasts the two paths for ETH stablecoin balances and is the canonical reference for the dimension.

### What this means for Quality Hub triage doc/skill design

When triaging a per-token Quality Hub FAIL, capture the meta-dimension alongside the flavor classification:

```
verdict: F1 — Legacy address-balance narrower
legacy_source: vendor_pass_through
fix_path: mirror vendor exclusions via crosswalk seed-add (no direct-fix option)
```

vs.

```
verdict: F3 — Legacy categorical under-counting
legacy_source: our_compute
fix_path: Fork A or Fork B (decision pending)
```

The classification of the meta-dimension changes the conversation about Fork A/B and changes whether "fix legacy" is even on the table.

---

## How triage routes between flavors and adjacent categories

A new Quality Hub FAIL entry routes through this decision tree:

1. **Is this a USD-denominated metric on the current date, with `supply_native` PASS?** → A1 (pricing-feed lag). Defer to T+1.
2. **Is this a `holder_count` / tokenholder metric with a structural ~5-20% delta?** → A2 (tokenholder dust). Adopt nextgen canonical.
3. **Is this a DAU metric where the comparison view derives from the labeled view rather than the address_metrics cube?** → A3 (cube source mismatch). Re-point view.
4. **For supply / transfer-volume per-token entries** — diagnose by direction + magnitude:
   - **Nextgen ≈ 0, legacy populated** → F2a or F2b (pricing-side seed gap). Add row to the relevant CG-side seed.
   - **Three-tier shape: raw pool > nextgen scrubbed > legacy** → F1 (legacy narrower). Add crosswalk row to `protocol_contracts_token_relationships_seed.csv`.
   - **Nextgen > legacy with raw pool tight against nextgen** → F2c (token-issuer relationship missing). Add issuer crosswalk row.
   - **Nextgen > legacy by 1-20%, supply PASS, transfer FAIL** → F3 (legacy categorical). Decompose by `labeled_transfer_type`; ratify Fork A vs Fork B.
5. **In every case**: capture `legacy_source` (our_compute vs vendor_pass_through) for the affected metric. Routes the conversation about available fix paths and the realism of "fix legacy."

---

## Cross-references

- Slim-slice iteration runbook (single-contract slice for F1 / F2 fix iteration; 15-20 min loop): `nextgen_dbt/models/metrics/CLAUDE.md`
- Chain-wide catch-up (when F3 ratifies into a global filter change, regenerates the surface): `nextgen_dbt/models/metrics/CLAUDE.md` Phase 1 + Phase 2
- Flavor design (`_raw` + `_scrubbed`) — load-bearing for F3 Fork A scoping: `nextgen_dbt/documentation/metrics/flavors/README.md`
- `_scrubbed` definition (the column F3 Fork A would tighten): `nextgen_dbt/documentation/metrics/flavors/scrubbed.md`
- Dim editing patterns: `nextgen_dbt/models/dimensions/CLAUDE.md` (SCD2 retire-flag pattern)
- `relationship_type` vocabulary used in F1 and F2c fixes: `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md`
- Quality Hub SSOT cube: `nextgen_dbt/models/quality_hub/comparison/agg_comparison_chain_contract_date.sql`
- F2c shipped precedent: PR [#4877](https://github.com/Artemis-xyz/dbt/pull/4877) (XAUt Tether treasury crosswalk)
- A1 tracking: Issue [#4875](https://github.com/Artemis-xyz/dbt/issues/4875) (pricing-feed daily lag)
- Meta-dimension canonical reference: PR [#4559](https://github.com/Artemis-xyz/dbt/pull/4559) (Flipside-state vs Artemis credit/debit framing)

---

## Maintenance

When a new Quality Hub FAIL pattern surfaces that doesn't fit the existing taxonomy:

1. First confirm it's not a sub-flavor of F1 / F2 / F3 — most new entries will be (most fixes are seed-adds).
2. If it's genuinely distinct, add a new flavor or adjacent-category section here with: direction, magnitude range, root cause, fix shape, worked example, diagnostic procedure, meta-dimension interaction.
3. Update the TL;DR table and the triage decision tree.
4. PR the addition. Tag as doc-only / auto-merge candidate per the metrics-docs merge policy.

When a flavor's status changes (e.g., F3 Fork A vs Fork B is ratified, A1 is fixed at the feed layer, A2's canonical-semantic ratify ships): update the relevant section + cross-link the ratifying PR/issue in the cross-references list.
