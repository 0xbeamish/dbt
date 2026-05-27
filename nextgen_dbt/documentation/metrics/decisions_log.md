# Decisions log — INDEX

> **📍 Scope note:** This file is the **chronological INDEX** of ratified decisions for the metrics directory. Each entry below is a one-line pointer to a per-decision file under [`decisions/`](decisions/) or, for older entries, to the canonical inline section preserved at the bottom of this file. Per-file format ratified 2026-05-19 — new decisions land as standalone `decisions/YYYY-MM-DD-<slug>.md` artifacts (self-contained per the durable-source-of-truth rule).
>
> Related: [`flavors/decisions_log.md`](flavors/decisions_log.md) is the canonical comprehensive log for the `_observed` + `_filtered` flavor design (Phase 3). [`sunset_decisions_log.md`](sunset_decisions_log.md) is the historical `_p2p` + `_artemis` sunset log. This INDEX cross-references the protocol_contracts unified-design ratifications.

---

## 2026-05-19

- [Phase 1 junction crosswalk schema](decisions/2026-05-19-phase1-junction-crosswalk-schema.md) — additive medallion subtree + 4-value `relationship_type` enum lock + analyst enriched view; `parent_contract_address` stays during dual-write transition. (#4796)
- [`pegkeeper` → `peg_stability_mechanism` umbrella rename](decisions/2026-05-19-pegkeeper-umbrella-rename.md) — collapse `pegkeeper` + `psm` into one Level-1 umbrella, vendor moves to `contract_subtype`; 16-row migration + cross-repo sweep atomic. (#4796)
- [Phase 2 export + operator step](decisions/2026-05-19-phase2-export-and-operator-step.md) — seed-based migration from `parent_contract_address`; 67-row CSV (61 auto + 6 multi-bridge starters). (#4797, #4801)
- [MakerDAO USDC PSM intentional `is_current=TRUE`](decisions/2026-05-19-makerdao-usdc-psm-intentional-current.md) — row re-added under new umbrella, `parent_contract_address=NULL`, per-pair USDC semantic on crosswalk as `token_collateral_circulating`. (#4801)
- [Sky DssLitePsm row preserved](decisions/2026-05-19-sky-dsslitepsm-row-preserved.md) — Phase 1 smoke-test row exemplifies `token_collateral_circulating`; re-add 1-row follow-up if Phase 2 export overwrites it.
- [Phase 3 Option B two-filter anti-join](decisions/2026-05-19-phase3-option-b-two-filter-antijoin.md) — per-flavor `NOT EXISTS` anti-join with defense-in-depth (`contract_type` + `relationship_type` IN-lists); 6 enriched views rewritten. (#4804)
- [Path A regen sequencing](decisions/2026-05-19-path-a-regen-sequencing.md) — dim-first re-materialization with `lookback_days=95` widened backfill; canonical for every protocol_contracts schema-changing PR.
- [Phase 4 sequencing middleground](decisions/2026-05-19-phase4-sequencing-middleground.md) — composite FK + NEARVM land first; multi-bridge EVM backfill follows; SVM + XRPL Chris-gated. (#4813, #4814)
- [Phase 4 composite FK warn-then-error](decisions/2026-05-19-phase4-composite-fk-warn-then-error.md) — composite `(chain, contract_address)` FK enforcement on the crosswalk; both relationships tests at `severity=warn` at landing, flip to `error` post-soak. (#4814)
- [Phase 4 NEARVM extension](decisions/2026-05-19-phase4-nearvm-extension.md) — Rainbow + Omni Bridge wrap-mint rows + view migration; existing v1 vocabulary covers all known stablecoin semantics. (#4813)
- [API-down column rename incident](decisions/2026-05-19-api-down-column-rename-incident.md) — `status_lg_parity` → `status_lg_scrubbed` fast-cut to unblock QH frontend; lessons on paired-rename traps. (#4827)
- [QH vocabulary full-word `vs` pattern](decisions/2026-05-19-qh-vocabulary-full-word-vs-pattern.md) — `<source-A>_vs_<source-B>` pattern over closed `{legacy, scrubbed, raw, external}` set; 5 renames across 16 files. (#4830)
- [`_scrubbed` uniformity vs legacy per-chain asymmetry](decisions/2026-05-19-scrubbed-uniformity-vs-legacy-per-chain-asymmetry.md) — deliberate divergence; nextgen `_scrubbed` is MORE correct than legacy on the 4 known asymmetry axes by design.

## 2026-05-14

The original parity-audit ratifications (Forks A / B / C / D + audit doc seed + playbook format) predate the per-file decision pattern. Their content is preserved in the [Historical entries](#historical-entries-2026-05-14) section below.

- [Audit doc seeded as north-star reference](#2026-05-14--audit-doc-seeded-as-north-star-reference) — establishes the doc directory structure for the parity audit.
- [Fork A locked: F (Fix-on-Fold-in)](#2026-05-14--fork-a-locked-f-fix-on-fold-in-via-nextgen-assets) — parity-cube fold-in reads `gold_protocol_contracts`; no runtime joins to legacy dim. Foundational ratify for the [`_scrubbed` uniformity divergence](decisions/2026-05-19-scrubbed-uniformity-vs-legacy-per-chain-asymmetry.md) above.
- [Fork B locked: B1 (legacy dim as one-time seed input)](#2026-05-14--fork-b-locked-b1-legacy-dim-as-one-time-seed-input) — bulk migration captures legacy's existing coverage in one sweep.
- [Fork C locked: C5 (refined two-tier umbrella)](#2026-05-14--fork-c-locked-c5-refined-two-tier-umbrella) — `contract_type` umbrella + `contract_subtype` two-tier pattern; foundation for the [pegkeeper umbrella rename](decisions/2026-05-19-pegkeeper-umbrella-rename.md) above.
- [Fork D locked: D1 (ETH-only first; Phase 1a follows uniformly)](#2026-05-14--fork-d-locked-d1-eth-only-first-phase-1a-follows-uniformly) — Phase 1 = ETH-only; ETH-only stays paused per `project_phase_1a_chain_expansion_paused` memory.
- [Playbook format ratification](#playbook-format-ratification) — per-chain rollout playbook is markdown first; promote to `/skill` after empirical proving.

---

## Format (going forward)

New ratifications land as standalone files under `decisions/`. Each file is a complete durable artifact with this shape:

```markdown
# <Decision title>
**Ratified:** YYYY-MM-DD
**Status:** Implemented / In flight
**PR(s):** #NNNN
**Related:** [link to other decision files]
## Decision
## Rationale
## Alternatives considered
## Implementation
## Notes / Caveats
```

System-agnostic content per the durable-source-of-truth rule — no external planning-doc refs; PR citations inline; cross-references via in-repo paths only.

Append a new one-liner to the chronological section above when adding a new decision file. Group by date heading (`## YYYY-MM-DD`).

---

## Historical entries (2026-05-14)

The following entries predate the per-file decision pattern (ratified 2026-05-19). Their content is preserved here for trace continuity.

### 2026-05-14 — Audit doc seeded as north-star reference

**Ratified by:** Chris
**Lens(es):** Synthesis intent (pre-lenses)
**Impact:** establishes the doc structure + Lens 2 content + PLACEHOLDER stubs for the other lenses.
**Reference docs:** this directory (`nextgen_dbt/documentation/metrics/`)
**Implementation status:** merged

#### Decision

Create `nextgen_dbt/documentation/metrics/` as the authoritative reference for the legacy → parity → nextgen-new methodology audit. Structure as 6 subdirectories (one per lens) + synthesis + decisions log. Designed for ongoing teammate additions, not a one-shot snapshot.

#### Rationale

Phase 2 of the parity work surfaced multiple semantically-related findings across 4 parallel lenses. Without a single reference surface, the findings risk fragmenting across transient planning docs that don't cross-reference. This doc consolidates the findings + provides the canonical structure for future synthesis dispatches.

#### Implementation

- Doc seed PR (Bolton).
- Follow-up commits across lenses.
- Synthesis fold-in after all 4 lenses land.

---

### 2026-05-14 — Fork A locked: F (Fix-on-Fold-in via nextgen assets)

**Ratified by:** Chris
**Impact:** parity-cube fold-in uses nextgen-native `gold_protocol_contracts`; no runtime joins to legacy dim; H deferred.
**Reference docs:** [`synthesis/next_steps.md`](synthesis/next_steps.md) §1 Fork A; [`nextgen_architecture/treasury_premint_semantic_alignment.md`](nextgen_architecture/treasury_premint_semantic_alignment.md) §6
**Implementation status:** LIVE in prod via Phase 3 (#4804) — see [`decisions/2026-05-19-phase3-option-b-two-filter-antijoin.md`](decisions/2026-05-19-phase3-option-b-two-filter-antijoin.md) and [`decisions/2026-05-19-scrubbed-uniformity-vs-legacy-per-chain-asymmetry.md`](decisions/2026-05-19-scrubbed-uniformity-vs-legacy-per-chain-asymmetry.md)

#### Decision

Fork A resolves to **Option F (Fix-on-Fold-in)** — the parity cube reads `gold_protocol_contracts` (nextgen-native, no runtime legacy join) and applies legacy methodology via a CASE-WHEN supply-zeroing layer + transfer mint/burn tagging. Option M (Mirror Verbatim with runtime legacy join) is rejected. Option H (Hybrid mirror parity_v1 then deprecate legacy) is deferred — not foreclosed but not the primary path.

#### Rationale

F decouples nextgen runtime from legacy dim. The 4 known legacy asymmetries (sei / avalanche / polygon / arbitrum per Peter Lens 1 §9) become fix-on-fold-in opportunities — corrected during the migration step rather than mirrored bit-for-bit. Parity surface ends up MORE correct than legacy on those 4 axes; Chris-ratified deliberate divergence.

#### Implementation

- Phase 2 dispatch chain per [`rollout_playbook.md`](rollout_playbook.md) §"PER-CHAIN SEED PR" + §"PARITY-CUBE FOLD-IN PR".
- 3 legacy bugs (dbt#4567 arbitrum / #4568 avalanche+polygon / #4569 sei) **stay open as tracking issues — no legacy-side implementation fix in Phase 2.** Parity surface is corrected; legacy remains buggy on those axes by design.

---

### 2026-05-14 — Fork B locked: B1 (legacy dim as one-time seed input)

**Ratified by:** Chris
**Impact:** seed-PR migration sweeps `fact_<chain>_stablecoin_premint_addresses` + `bridge_addresses` (17 chains per Joanna Lens 3) into nextgen `protocol_contracts_seed.csv`.
**Reference docs:** [`synthesis/next_steps.md`](synthesis/next_steps.md) §1 Fork B; [`nextgen_architecture/option_x_recommendation.md`](nextgen_architecture/option_x_recommendation.md) Part 1
**Implementation status:** ETH landed (Phase 1 #4796); other chains paused per `project_phase_1a_chain_expansion_paused` memory.

#### Decision

Fork B resolves to **Option B1 (legacy dim as one-time seed input)** — fast bootstrap that captures legacy's existing coverage in one sweep. Option B2 (scratch-curate nextgen-native) is documented as the future-state path ("legacy is our universe right now"); B3 hybrid is functionally absorbed into B1 since Fork A=F already implements fix-on-fold-in for the known asymmetries during migration.

#### Rationale

"Legacy is our universe right now" — per ratified design. The 19 legacy dim entries (17 chains, 19 (chain, table) pairs per Joanna Lens 3 §1) represent the existing universe of premint/bridge addresses. Bulk migration captures that coverage; scratch-curation is the long-term steady-state but not the bootstrap path.

#### Implementation

- Per-chain seed PRs per [`rollout_playbook.md`](rollout_playbook.md) §"PER-CHAIN SEED PR". ETH first (Phase 1), then chain-by-chain sweep (Phase 1a).
- Each row reclassified to `contract_type='treasury'` + appropriate `contract_subtype` per the umbrella mapping (see Fork C below).

---

### 2026-05-14 — Fork C locked: C5 (refined two-tier umbrella)

**Ratified by:** Chris (ratify + ratify schema-near-data principle)
**Impact:** schema enum already supports the umbrella pattern; consumer-flag rename + 'premint' legacy-backward-compat note land in implementation PR.
**Reference docs:** [`synthesis/next_steps.md`](synthesis/next_steps.md) §1 Fork C; [`nextgen_architecture/treasury_premint_semantic_alignment.md`](nextgen_architecture/treasury_premint_semantic_alignment.md); [`nextgen_architecture/rename_history_audit_pending.md`](nextgen_architecture/rename_history_audit_pending.md)
**Implementation status:** umbrella pattern landed at Phase 1 (#4796) — see [`decisions/2026-05-19-pegkeeper-umbrella-rename.md`](decisions/2026-05-19-pegkeeper-umbrella-rename.md) for the subsequent `pegkeeper` → `peg_stability_mechanism` collapse.

#### Decision

Fork C resolves to **Option C5 (refined two-tier umbrella ALREADY in schema)**:

- `contract_type` umbrella values for parity logic: `'treasury'`, `'bridge'`, `'peg_stability_mechanism'` as peer first-class. The peg_stability_mechanism category earned first-class status because algorithmic supply management is semantically distinct from passive reserve / bridge holding.
- `contract_subtype` captures implementation-specific values per umbrella: `reserve` / `primary_reserve` / `minter` / `protocol_owned_liquidity` under `treasury`; `wormhole` / `layerzero_oft` / `circle_cctp` / `stargate` / `axelar` under `bridge`.
- `'premint'` **kept in `contract_type` enum** as legacy backward-compat. Inline schema comment marks it as legacy term — new entries use `'treasury'` + appropriate `contract_subtype`.
- Consumer flag `is_reserve_address` **renamed to `is_circulating`** with case flipped to positive (TRUE = normal circulating supply; FALSE = excluded for parity logic).

#### Rationale

The schema already encodes the umbrella pattern via `contract_type` + `contract_subtype`. No schema-enum change needed. The Peter A1 grep gate from `rename_history_audit_pending.md` is no longer blocking — Chris's ratify directly resolves the terminology question: keep `'premint'` for backward-compat, treat `'treasury'` + subtype as the canonical pattern.

`is_circulating` (positive-case flag) reads more naturally in downstream consumer SQL than the negative `is_reserve_address`. Aligns with the typical filter shape `WHERE is_circulating = TRUE`.

#### Implementation

- Schema enum stayed unchanged at Fork C ratify; superseded at Phase 1 (#4796) where `pegkeeper` collapsed into `peg_stability_mechanism`.
- Consumer flag rename landed in the parity-cube fold-in PR per the rollout playbook.
- 'premint' deprecation: inline schema comment marks legacy.

---

### 2026-05-14 — Fork D locked: D1 (ETH-only first; Phase 1a follows uniformly)

**Ratified by:** Chris
**Impact:** Phase 1 = ETH-only. Arbitrum + 15 other chains follow in Phase 1a per the same playbook pattern.
**Reference docs:** [`synthesis/next_steps.md`](synthesis/next_steps.md) §1 Fork D; [`rollout_playbook.md`](rollout_playbook.md) §"PER-CHAIN SEED PR"
**Implementation status:** ETH landed (Phase 1 #4796); Phase 1a paused per `project_phase_1a_chain_expansion_paused` memory.

#### Decision

Fork D resolves to **Option D1 (ETH-only first)**. Arbitrum's $3.75B fake-supply asymmetry (dbt#4567) is captured in Phase 1a as the first follow-up chain, NOT bundled into Phase 1 (which would scope-creep the first cut). The other 15 chains follow Phase 1a uniformly per the rollout playbook.

#### Rationale

Tightest blast radius for Phase 1; ETH is the densest dim surface (17 premint + 9 bridge rows on ETH alone, the bulk of the 17-chain universe per Joanna Lens 3 inventory). Phase 1 lessons inform the Phase 1a sequencing.

#### Implementation

- Phase 1: ETH seed PR + parity-cube fold-in PR per [`rollout_playbook.md`](rollout_playbook.md).
- Phase 1a: chain-by-chain seed PRs (arbitrum first for the $3.75B impact, then the 15 others in row-count-descending order or operator preference).
- Phase 2 (future): scratch-curated nextgen-native maintenance per Fork B's future-state.

---

### Playbook format ratification

**Per ratified design:** the per-chain rollout playbook is **markdown first** ([`rollout_playbook.md`](rollout_playbook.md)). Promote to a `/skill` once ETH + Phase 1a have proven the sequence empirically.

---

## Next-steps enumeration

A comprehensive enumeration of ALL POTENTIAL next steps for the Phase 2 audit lives at [`synthesis/next_steps.md`](synthesis/next_steps.md) — 4 implementation forks (A/B/C/D) + dispatch-list PRs + cross-fleet asks + sequencing lean. As decisions ratify, locked decisions move from `next_steps.md` to per-file artifacts under `decisions/`.
