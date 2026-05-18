# Rename history — premint → treasury — and pending reconciliation audit

**Purpose:** record the historical rename context that explains the EVM `treasury`/`premint` empirical pattern, plus the open audit item for full terminology reconciliation across legacy + nextgen.

**Source:** Chris's ratify (rename history recall + audit ratification). Cross-link: [`treasury_premint_semantic_alignment.md`](treasury_premint_semantic_alignment.md).

---

## §1 — Rename history note

per ratified design: nextgen renamed `premint` → `treasury` historically. That rename has not been propagated consistently across the platform, which is why:

- **EVM has 0 `contract_type='premint'` rows today** (per [`data_coverage_gaps.md`](data_coverage_gaps.md)). Addresses that were originally classified as `premint` on EVM were re-classified under `treasury` when the rename landed for the EVM consumer surface.
- **All 16 `contract_type='premint'` rows are on Solana** (per [`data_coverage_gaps.md`](data_coverage_gaps.md)). The Solana classification predates the rename or was layered in by a different operator pass; the historical `premint` term survives there.
- **Ethena MintingV2 on Ethereum is classified as `contract_type='treasury'`** (per [`ethena_mintingv2_misclassification.md`](ethena_mintingv2_misclassification.md)). Under the legacy `ethereum.premint_addresses` framing this address IS premint; under the post-rename nextgen EVM framing it became `treasury`. Same address, different label, different time.
- **Cross-VM filter inconsistency** (per [`cross_vm_filter_inconsistency.md`](cross_vm_filter_inconsistency.md)) — EVM enriched view filters `IN ('treasury', 'bridge')`; MoveVM/SVM filter `IN ('treasury', 'premint')`. This isn't an intentional per-VM design choice; **it reflects different points in time when the rename was applied to each VM's consumer surface.** EVM was renamed; MoveVM/SVM weren't (or the consumer code wasn't updated to match).

The semantic equivalence already documented in [`treasury_premint_semantic_alignment.md`](treasury_premint_semantic_alignment.md) §3 ("functional equivalence for parity logic") holds: regardless of label, both classifications represent the same role downstream. The schema-level distinction in the `contract_type` enum (preserving both values) is intentional — analysts can still differentiate "entity-controlled wallet" from "address that received initial supply" — but the post-rename EVM convention collapses both into `treasury` operationally.

### Implications for the implementation pattern

The refined Option X in [`treasury_premint_semantic_alignment.md`](treasury_premint_semantic_alignment.md) §4 stands, but with a clearer rationale:

- **Part 2 (data migration) becomes a "rename-aware backfill"** rather than a clean greenfield population. The 17 ethereum premint addresses from legacy `ethereum.premint_addresses` may already be in `gold_protocol_contracts` as `contract_type='treasury'` — the migration step is to either (a) reclassify them to `premint` to match legacy semantics + Solana convention, or (b) keep them as `treasury` and document that nextgen post-rename uses `treasury` as the canonical EVM term.
- **Part 3 (consumer predicate extension)** — extending EVM `IN ('treasury', 'bridge')` to `IN ('treasury', 'bridge', 'premint')` becomes a forward-compatibility extension. EVM doesn't have premint rows today (post-rename), but the predicate is ready when they appear (e.g., post-data-migration in Part 2, or from Solana-style operator pass on other EVM chains).

Either decision (reclassify-or-keep) is unblocked by the audit below.

---

## §2 — Pending audit item — full terminology reconciliation

**Status:** OPEN. Pending Chris ratify on terminology decision after the audit completes.

### Action items

#### A1 — Grep legacy SQL for `'treasury'` usage

Peter Lens 1 (per [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md), PLACEHOLDER) identified `premint` + `bridge` as the active legacy dim classifications. We need to verify whether `'treasury'` also appears in legacy SQL — either as a distinct dim type, an alternative spelling in some chain's macros, or an unrelated semantic.

Concretely:

- `grep -rn "treasury" projects/dbt/macros/stablecoins/` — check the labels macro + transfers macro for any `treasury` references.
- `grep -rn "treasury" projects/dbt/models/staging/` per chain — check if any chain has a `fact_<chain>_stablecoin_treasury_addresses` analogue table.
- Cross-reference against the canonical legacy dim catalog (Joanna Lens 3 §1 inventory at [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md), PLACEHOLDER).

Owner: Peter (Lens 1 fold-in extension) — Lumbergh routing per [`treasury_premint_semantic_alignment.md`](treasury_premint_semantic_alignment.md) §5 sequencing.

#### A2 — Decide in/out/union of the terminology

After A1 lands, three possible outcomes:

| Outcome | Implication for nextgen |
|---|---|
| **Treasury does NOT appear in legacy** (only premint + bridge) | Nextgen's post-rename `treasury` is a nextgen-native term. Legacy = `premint`/`bridge`; nextgen = `treasury` (+ kept-around `premint` for analyst fidelity). Migration is purely a label-change. |
| **Treasury appears in legacy with the SAME semantic as premint** | Confirms the rename was deliberate; the two terms are synonyms. Decision: pick one as canonical going forward (likely `treasury` since EVM is post-rename); deprecate the other or document the alias. |
| **Treasury appears in legacy with a DIFFERENT semantic from premint** | The rename collapsed two distinct concepts. Design implication: the nextgen `treasury` label may be carrying two semantics (post-rename premint AND legacy-original treasury) that downstream consumers can no longer distinguish. Requires schema-level fix or per-row re-classification audit. |

The third outcome is the most architecturally expensive; the first is the cheapest. The audit needs to land before we lock the implementation pattern for §4 Part 2 (data migration shape).

#### A3 — If BOTH exist in legacy with different semantics, design accordingly

If A2 outcome 3 holds:

- Add a new `contract_subtype` value (e.g., `premint`, `treasury_holding`, `treasury_minter`) to disambiguate while keeping the `contract_type` enum coarse-grained.
- OR re-purpose the existing `contract_subtype` values per [`schema.md`](schema.md) §"Column inventory" line "For treasuries: reserve/primary_reserve/minter/protocol_owned_liquidity" — the `minter` subtype likely captures the "premint-style" semantic if it predates the rename.
- Cross-VM consumer predicates would need to handle both classifications uniformly for parity logic regardless of how the schema distinguishes them.

This is the contingent-on-A2 design step; deferred until A1 + A2 resolve.

### Sequencing

1. **A1** — Peter runs the grep (Lens 1 fold-in extension; ~15-30min).
2. **A2** — Lumbergh + Chris decide based on A1 results (~tg sync).
3. **A3 (conditional)** — Bolton designs the disambiguation schema if A2 outcome 3 holds; otherwise skip.
4. **Implementation** — the refined Option X seed-PR + consumer-predicate-extension PR per [`treasury_premint_semantic_alignment.md`](treasury_premint_semantic_alignment.md) §4 proceeds with the terminology decision locked.

---

## §3 — Why this matters for the M/F/H synthesis fork

Per [`treasury_premint_semantic_alignment.md`](treasury_premint_semantic_alignment.md) §6, the primary path is **Option F (Fix-on-Fold-in)** via nextgen assets. The rename history + the pending audit refine Option F's data-migration step:

- If A2 lands as outcome 1 (treasury is nextgen-native) — the migration is a pure label-change from legacy `premint` semantic to nextgen `treasury` semantic; no schema work.
- If A2 lands as outcome 2 (synonyms) — pick the canonical term + alias the other; no schema work.
- If A2 lands as outcome 3 (different semantics) — schema disambiguation work AND data-migration work both required; bigger fold-in scope.

Option F's seed-PR scope therefore depends on the audit outcome. Recommend Lumbergh dispatch Peter's A1 grep before locking the seed-PR shape.

---

## §4 — Cross-references

- [`treasury_premint_semantic_alignment.md`](treasury_premint_semantic_alignment.md) — the parent doc this extends. The semantic distinction (§1) + functional equivalence (§3) + implementation pattern (§4) all stand; this doc adds rename context + audit dependency.
- [`schema.md`](schema.md) — gold_protocol_contracts schema; `contract_type` enum line + `contract_subtype` "minter" reference.
- [`data_coverage_gaps.md`](data_coverage_gaps.md) — the 0-EVM-premint-rows empirical fact this rename history explains.
- [`ethena_mintingv2_misclassification.md`](ethena_mintingv2_misclassification.md) — single-row anchor; resolution depends on A2 outcome.
- [`cross_vm_filter_inconsistency.md`](cross_vm_filter_inconsistency.md) — the EVM vs MoveVM/SVM divergence this rename history explains.
- [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md) — Peter's Lens 1 (PLACEHOLDER) — A1 grep target.
- [`../synthesis/open_questions.md`](../synthesis/open_questions.md) — the audit item is also cross-linked there as a pending pre-implementation decision.
- Source: Chris's ratify.
