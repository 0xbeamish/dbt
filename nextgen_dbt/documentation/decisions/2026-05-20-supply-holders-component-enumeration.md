# Supply + Holders — component-enumeration redesign

**Status:** Adopted (initial implementation 2026-05-20; view-layer refactor + 5th component 2026-05-21 per Chris's PR #4988 review; canonical QH adapter update 2026-05-26)
**Date:** 2026-05-20 (decision); 2026-05-21 (view-layer refactor); 2026-05-26 (QH canonical observation refactor)
**Authors / Ratify:** Chris Rogers (decision + review); Erlich-fleet (Dinesh implements; multi-lens audit by Erlich/Gilfoyle/Dinesh/Jian-Yang)
**Scope:** `vw_evm_address_balances_enriched` (per-component booleans), `agg_daily_evm_supply_metrics_chain_contract`, `agg_daily_evm_supply_metrics_chain_asset_class`, and the canonical Quality Hub adapter.

> **2026-05-26 implementation update:** The supply/holders arithmetic is unchanged, but the downstream home moved from retired per-metric comparison views into `quality_hub_preferred_comparison_source_rows()` feeding `agg_quality_hub_metric_observations`. Historical references below to ~~comparison views~~ should now be read as the canonical Quality Hub source adapter unless explicitly discussing pre-refactor history.

## Decision

Replace the prior 2–3-tier flavor stack on the supply + holders cubes (`_raw` / `_scrubbed` / `_dust_filtered`) with an explicit **5-component decomposition** plus a total column.

### Canonical-home choice: view layer

Per-component classification booleans live on `vw_evm_address_balances_enriched` next to the existing `is_circulating_for_this_token__scrubbed` umbrella flag. This aligns with `nextgen_dbt/models/core/evm/CLAUDE.md`'s architectural principle (*"Base tables don't store dim classifications. Views re-join to dims for current/point-in-time truth"*) and the view's own docstring (*"The view encodes what we KNOW — consumers decide how to USE it. No conditional calculations baked in"*).

The supply cubes consume these booleans directly; they do not re-implement classification logic. A new EXISTS clause per component lives in the view; both cubes get the same source of truth by construction.

### Cube column shape

**Renames:**
- `supply_{usd,native}_raw` → `total_supply_{usd,native}`
- `holder_count_raw` → `total_holders`

**Drops:**
- `supply_{usd,native}_scrubbed`
- `holder_count_scrubbed`
- `holder_count_dust_filtered`

**Adds (5 components per metric, supply AND holders):**
- `bridged_*` — `contract_type='bridge'` + `relationship_type='token_bridge_lock'`
- `treasury_*` — `contract_type='treasury'` + `relationship_type='token_issuer_held'`
- `premint_*` — `contract_type='premint'` + `relationship_type='token_issuer_held'`
- `peg_stability_*` — `contract_type='peg_stability_mechanism'` + `relationship_type='token_issuer_held'`
- `wrap_mint_*` — `contract_type='wrapper'` + `relationship_type='token_wrap_mint'`

The 5 components are exactly the canonical-pair members of the existing `scrubbed_exclusion_contract_types()` × `scrubbed_exclusion_relationship_types()` umbrella. Their union (OR of the 5 booleans) equals `NOT is_circulating_for_this_token__scrubbed` for canonical-pair rows in the dim.

**Derived at the Quality Hub adapter layer:**
```
circulating_supply = total_supply - bridged - treasury - premint - peg_stability - wrap_mint
circulating_holders = total_holders - bridged - treasury - premint - peg_stability - wrap_mint
```

The legacy-parity-comparison arm (`legacy_qh_source='nextgen_scrubbed'` mapped to `metric_type='circulating'`) consumes the adapter-derived circulating, replacing what `_scrubbed` and `holder_count_dust_filtered` did before. The `circulating_residual(metric_suffix)` macro at `macros/comparison/circulating_residual.sql` is the single source of truth for the 5-component subtraction.

## Context

### Prior shape

Pre-redesign, the supply + holders cubes emitted a flavor stack:
- `_raw` — full universe, every holder counted. NULL balance_usd passed through.
- `_scrubbed` — Fork C5 umbrella applied via the upstream `is_circulating_for_this_token` boolean (treasury / bridge / peg_stability_mechanism / premint addresses zeroed).
- `_dust_filtered` (holder_count family only) — compositional on `_scrubbed`, additionally filtered by `balance_usd >= 0.005` to mirror the legacy `stablecoin_supply > 0` predicate's accidental 2-decimal storage-precision floor.

The QH primary parity arm consumed `holder_count_dust_filtered` (per Bolton's PR #4928), giving the tightest legacy mirror at the cost of carrying the legacy's quirks forward.

### Multi-lens audit findings (2026-05-20)

The cross-fleet metrics-evm audit (`erlich/planning/2026-05-20-dbt-metrics-evm-multilens-synthesis.md`) surfaced two relevant findings:

1. The `_dust_filtered` flavor was an artifact of legacy-imitation parity — it mirrored a storage-precision floor, not a deliberately-designed semantic. Documented inline in the supply cube but with no shared rationale; if new flavors landed (`_compliant`, `_treasury_excluded`), the dimension would live in informal convention.
2. The `_scrubbed` Fork C5 umbrella collapsed 4 distinct exclusion categories (bridge, treasury, premint, peg_stability_mechanism) into a single boolean. Operators could not see WHICH addresses contributed to the divergence between `_raw` and `_scrubbed` without re-deriving the breakdown from the labeled view at query time.

The audit did NOT deeply consider view-layer placement for the per-component booleans. The initial 2026-05-20 dispatch directed cube-side classification (LEFT JOINs + BOOL_OR pre-aggregation inside `enriched_intervals` CTE). Chris's PR #4988 review (2026-05-21) correctly redirected to the view layer: classification is the view's canonical responsibility, the cube should consume it. The view-layer shape is smaller in total LOC, eliminates the BOOL_OR fanout-protection footgun, and surfaces the per-component flags to other downstream consumers uniformly.

### Decision drivers

- **Operator visibility.** With 5 named components, operators reading a supply row can see "X dollars bridged, Y dollars treasury, Z dollars premint, W dollars peg-stability, V dollars wrap-mint." Under the Fork C5 umbrella, all five collapsed into a single subtraction.
- **Sum-of-parts decomposition principle.** Each component is a non-negative subset of total. Circulating = total - (5 components). Mutation in any single component's classification logic is detectable via a schema test (sum-of-parts upper bound).
- **Legacy-divergence as a feature, not a bug.** Dropping `_dust_filtered` accepts that nextgen will report a higher holder count than legacy on stablecoins (legacy's $0.005 floor silently dropped sub-cent holders). The divergence surfaces as a deliberate signal — operators must internalize that nextgen counts more holders than legacy does, because legacy hid them.
- **Two-filter classification (defense-in-depth).** Each per-component EXISTS in the view classifies via BOTH `contract_type` AND `relationship_type`. Single-filter on `contract_type` alone would misclassify the MakerDAO USDC PSM case (`contract_type='peg_stability_mechanism'` + `relationship_type='token_collateral_circulating'` — USDC is third-party collateral, not issuer-controlled). Two-filter correctly leaves it in circulating supply. See `models/dimensions/protocol_contracts/CLAUDE.md` for the canonical vocabulary.
- **View-layer canonical home.** Classification belongs in the layer designed to hold it. The view's `is_circulating_for_this_token__scrubbed` already does the canonical anti-join via the macros; the 5 per-component booleans are the per-pair decomposition of the same anti-join. Adding them upstream uses the same dim joins, avoids cube-side LEFT JOIN duplication, and exposes the flags to any downstream consumer (cube, ad-hoc analyst query, future labeled-view consumer).
- **Full 5-of-5 alignment with the macro registry.** The original 4-component design omitted `wrapper` (matched 4 of the 5 types in `scrubbed_exclusion_contract_types()`), creating a silent divergence between cube-derived circulating and view `__scrubbed` once wrapper rows landed in the dim. Closing to 5 components keeps the two surfaces in lockstep.

## Rationale

### Why component enumeration over flavor stack

A flavor stack is a sequence of filters that produces a single derived number per row. A component enumeration is a partition of the underlying balance set into named subsets, each materialized independently. The arithmetic relationship between them is explicit and inspectable. The flavor stack's `_scrubbed` answers "what does legacy think?"; the component enumeration's 5 columns + total answer "where IS the supply?" — a more fundamental shape.

### Why classification lives on the view, not the cube

The view layer is the canonical home for address-pair classification per the architectural principle. Moving classification to the cube fragments the truth: cube-side EXISTS, view-side `__scrubbed`, and any future analyst query would each re-implement the same JOIN. The view-layer approach pays the JOIN cost once and surfaces the per-component booleans uniformly.

The view's docstring already commits to this shape: *"No conditional calculations baked in"* — the 5 booleans are not conditionals on the data, they're classification flags emitted alongside the data. Consumers (this PR's cubes, plus any future consumer) apply the flags at aggregation time.

### Why circulating is view-derived rather than cube-materialized

Per Chris's design ratify 2026-05-20: keep the cube focused on classification (5 components + total). The comparison views are the right layer for parity-comparison framing — they're where legacy and nextgen meet and the methodological choice ("what counts as circulating?") is operator-visible. Pushing the subtraction to the view keeps the cube's invariants tight (each column is a SUM/COUNT against a CASE-classified subset) and the parity-decision visible to a reviewer reading the view SQL.

### Why drop `_dust_filtered`

The $0.005 USD floor on holder_count is not a methodological choice — it's an artifact of legacy storing USD at 2-decimal precision. The legacy filter `stablecoin_supply > 0` over a 2-decimal column silently drops addresses with sub-cent USD balances. Nextgen's full-precision floats do not have this floor. Carrying the legacy artifact forward as a permanent column anchors nextgen to a quirk of legacy's storage; dropping it accepts the divergence as a signal.

A deliberately-designed dust-filter semantic could be re-added later as its OWN named metric with a defended threshold + operator-meaningful rationale — NOT a parity-matching artifact. That is a future decision, not bundled into this redesign.

### Why all 5 components (including wrap_mint) ship in v1

`scrubbed_exclusion_contract_types()` already lists 5 types (`treasury`, `bridge`, `peg_stability_mechanism`, `premint`, `wrapper`). A 4-component residual silently diverges from `is_circulating_for_this_token__scrubbed` the moment a wrapper row lands in the dim. Today no wrapper rows exist for stablecoins, but the macros are forward-compat by design. Closing to 5-of-5 matches the macro registry and preserves the invariant `circulating = NOT is_circulating_for_this_token__scrubbed` (modulo cross-pair dim quality issues, which are out-of-scope dim concerns).

## Implications

### QH parity-comparison surface

On stablecoin tokenholder_count, QH will show new "fail" rows on the legacy-vs-nextgen-scrubbed parity arm. The divergence is the legacy dust floor — addresses with sub-cent USD balances are counted in nextgen circulating but excluded from legacy. Operators consuming QH parity dashboards must internalize that this is a deliberate methodology divergence, not a regression.

The supply-axis parity arm is also affected but the divergence is smaller in magnitude: legacy's COALESCE-to-1 fallback for missing pricing slightly inflates totals on pricing-gap dates; nextgen's view-derived circulating uses honest balance_usd (NULL passes through). Both shapes are reasonable; the divergence is bounded by upstream pricing-gap incidence.

### Cube-shape implications

The contract-grain cube emits 18 columns of metric data per row (1 total + 5 components, replicated across {usd, native, holders} axes — minus the chain-grain native-omitted entries on the chain-grain sibling). The `value_hash` definition expands to cover the new column set. `metric_hash` is unchanged — same (date, chain, contract, asset_class) grain.

**2026-05-26 implementation update:** ~~`on_schema_change: append_new_columns` handles the additions on a normal incremental, but the renames + drops require `--full-refresh` per the Mode A canonical chain-wide catch-up runbook (`nextgen_dbt/models/metrics/CLAUDE.md`).~~ Metrics cubes intentionally use `on_schema_change: fail`; schema additions, renames, and drops must be explicit deployment events rather than silent incremental drift. Component-enumeration changes therefore require the Mode A canonical chain-wide catch-up runbook (`nextgen_dbt/models/metrics/CLAUDE.md`) or an equivalent bounded historical restatement.

### Bolton's #4927/#4928 partial back-out

Bolton's PR #4927 (compositional `_dust_filtered`) and #4928 (QH primary-arm switch to `holder_count_dust_filtered`) are partially backed out by this redesign:
- The `_dust_filtered` column is dropped entirely.
- The QH parity arm shifts from `holder_count_dust_filtered` to view-derived `circulating_holders`.

The back-out is intentional, not a regression — the new design captures the same semantic intent (legacy-parity-comparison arm) via an explicit, decomposable construct. The compositional pattern Bolton ratified is preserved: each component is its own filter on top of total, the same shape `_dust_filtered` had on top of `_scrubbed`. The vocabulary moves from "compositional flavors" to "named components."

### Forward extensibility

Adding a 6th component (e.g., `lp_held_*` for AMM LP positions, or `staked_for_governance_*`) is a schema-level extension that follows the existing pattern:
1. Add an EXISTS clause to `vw_evm_address_balances_enriched` emitting `is_<name>_for_this_token`.
2. Add the SUM/COUNT-DISTINCT columns to both cubes' aggregation.
3. Add the column descriptions to `schema.yml`.
4. Add the new component to the sum-of-parts upper-bound test equation.
5. Add the new component to `circulating_residual` macro's subtraction.
6. Update the vocabulary table in `models/dimensions/protocol_contracts/CLAUDE.md` if a new `relationship_type` is involved.

Future components MUST follow the two-filter (`contract_type` + `relationship_type`) classification pattern.

### Mutation-resistance

The schema.yml encodes sum-of-parts upper-bound invariants on each cube:
- `total_supply_native >= bridged_supply_native + treasury_supply_native + premint_supply_native + peg_stability_supply_native + wrap_mint_supply_native`
- Same for USD axis + holders axis (6 tests total — 3 per cube)

Corrupting any single component column (data-side) via a CASE-WHEN over-allocation pushes `components_sum > total` and fires the test. The invariant is enforced at the cube grain; comparison views consume it via the `circulating_residual` macro, which encodes the canonical 5-component subtraction.

## Future state

A deliberately-designed dust-filter semantic could be re-introduced as its own named metric (e.g., `meaningful_holders` — "addresses with >$X balance per the operator-meaningful threshold X"). That would be a deliberate methodology, not a parity-matching artifact. Out of scope for this redesign.

The view's `is_circulating_for_this_token__scrubbed` (via the macros) and the 5 per-component flags now ship in parallel — the same anti-join logic, decomposed two ways. The 5-component flags are strictly the canonical-pair members of the umbrella exclusion-set; cross-pair rows (e.g. `bridge` + `token_issuer_held`) would fire `__scrubbed` without firing any per-component flag. Those are dim-quality issues to surface upstream, not by-design divergences.

## Cross-references

- Multi-lens synthesis: `erlich/planning/2026-05-20-dbt-metrics-evm-multilens-synthesis.md`
- L2 (model shape) audit: `dinesh/planning/2026-05-20-dbt-metrics-evm-lens2-shape.md`
- L1 (architecture) audit: `gilfoyle/planning/2026-05-20-dbt-metrics-evm-lens1-architecture.md`
- Dim vocabulary: `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md`
- Core/evm architectural principle: `nextgen_dbt/models/core/evm/CLAUDE.md` ("Materialization Boundary" section)
- Preceding work: #4927 (compositional `_dust_filtered`), #4928 (QH primary-arm switch) — partial back-out by this PR
- Pilot Phase 1 of 4 (chain×token grain flavor pairs): #4976 (merged 2026-05-20)
- Implementation PR: #4988 (Chris-reviewed 2026-05-21 — view-layer refactor)
- Co-located cube doc: `nextgen_dbt/models/metrics/evm/cubes/__supply_holders_component_enumeration.md`
