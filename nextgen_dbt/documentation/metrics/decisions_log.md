> **📍 Scope note:** This document is part of the legacy→parity audit (Phase 2 context). The **current ratified production-flavor design** lives at [`flavors/`](flavors/) — start there for the canonical view. Navigation: [`INDEX.md`](INDEX.md). Summary: parity ≡ legacy `_all` filter recreation; nextgen `_raw` is a new unfiltered cut; **we ship both `_raw` + `_scrubbed`**. `_artemis` and `_p2p` are marked for retirement from QH/production consumption (legacy facts retained for historical reference). Related PRs: #4724 (D1), #4727 (bootstrap), #4733 (flavor docs), #4731 (skill). See [`sunset_decisions_log.md`](sunset_decisions_log.md) for chronological ratifications. **Note on Fork A entries below:** these document the parity-cube bridge work (Phase 2). The production-cube flavor design (`_raw` + `_scrubbed`, Phase 3) is a separate ratify tracked in `flavors/decisions_log.md` + `sunset_decisions_log.md`.

---

# Decisions log (append-only)

**Purpose:** ratified decisions from the metrics audit. Append-only — each entry represents a Chris-ratified decision with cross-fleet impact.

**Status:** SEED. Append entries as Chris ratifies.

---

## Format

Each entry:

```
## YYYY-MM-DD — [decision title]

**Ratified by:** Chris (tg msg <#>)
**Lens(es) feeding this decision:** Lens 1 / Lens 2 / Lens 3 / Lens 4 / synthesis
**Impact:** [implementation impact]
**Reference docs:** [pointers to relevant lens sections]
**Implementation status:** [dispatched / in-flight / merged / closed]

### Decision

[Single-paragraph decision narrative.]

### Rationale

[Why this path over alternatives.]

### Implementation
- [touchpoint 1]
- [touchpoint 2]
- [touchpoint 3]
```

---

## Entries

### 2026-05-14 — Audit doc seeded as north-star reference

**Ratified by:** Chris (tg msg 3496 + 3500)
**Lens(es):** Synthesis intent (pre-lenses)
**Impact:** establishes the doc structure + Lens 2 content + PLACEHOLDER stubs for the other lenses.
**Reference docs:** this directory (`nextgen_dbt/documentation/metrics/`)
**Implementation status:** PR open (Bolton)

#### Decision

Create `nextgen_dbt/documentation/metrics/` as the authoritative reference for the legacy → parity → nextgen-new methodology audit. Structure as 6 subdirectories (one per lens) + synthesis + decisions log. Designed for ongoing teammate additions, not a one-shot snapshot.

#### Rationale

Phase 2 of the parity work surfaced multiple semantically-related findings across 4 parallel lenses. Without a single reference surface, the findings risk fragmenting across transient planning docs that don't cross-reference. This doc consolidates the findings + provides the canonical structure for future synthesis dispatches.

#### Implementation

- Doc seed PR (Bolton, this PR).
- Follow-up commits: Peter (Lens 1), Joanna (Lens 3), Samir (Lens 4).
- Synthesis fold-in (Lumbergh + Chris) after all 4 lenses land.

---

(Append future entries below)

---

## Next-steps enumeration

A comprehensive enumeration of ALL POTENTIAL next steps for the Phase 2 audit lives at [`synthesis/next_steps.md`](synthesis/next_steps.md) — 4 implementation forks (A/B/C/D) + dispatch-list PRs + cross-fleet asks + sequencing lean. Per ratified design ("the doc should make it clear as to what the next steps are — all potential ones"). As Chris ratifies each fork, locked decisions move from `next_steps.md` to entries below.

---

## 2026-05-14 — Fork A locked: F (Fix-on-Fold-in via nextgen assets)

**Ratified by:** Chris
**Lens(es):** Bolton Lens 2 + Peter Lens 1 + cross-fleet synthesis
**Impact:** parity-cube fold-in uses nextgen-native `gold_protocol_contracts`; no runtime joins to legacy dim; H deferred.
**Reference docs:** [`synthesis/next_steps.md`](synthesis/next_steps.md) §1 Fork A; [`nextgen_architecture/treasury_premint_semantic_alignment.md`](nextgen_architecture/treasury_premint_semantic_alignment.md) §6
**Implementation status:** awaits dispatch
**Note (2026-05-18):** Fork A is parity-cube bridge work (Phase 2). The production-cube flavor design (`_raw` + `_scrubbed`) is a separate Phase 3 ratify — see [`flavors/decisions_log.md`](flavors/decisions_log.md) + [`sunset_decisions_log.md`](sunset_decisions_log.md).

### Decision

Fork A resolves to **Option F (Fix-on-Fold-in)** — the parity cube reads `gold_protocol_contracts` (nextgen-native, no runtime legacy join) and applies legacy methodology via a CASE-WHEN supply-zeroing layer + transfer mint/burn tagging. Option M (Mirror Verbatim with runtime legacy join) is rejected. Option H (Hybrid mirror parity_v1 then deprecate legacy) is deferred — not foreclosed but not the primary path.

### Rationale

F decouples nextgen runtime from legacy dim. The 4 known legacy asymmetries (sei / avalanche / polygon / arbitrum per Peter Lens 1 §9) become fix-on-fold-in opportunities — corrected during the migration step rather than mirrored bit-for-bit. Parity surface ends up MORE correct than legacy on those 4 axes; Chris-ratified deliberate divergence.

### Implementation

- Phase 2 dispatch chain per [`rollout_playbook.md`](rollout_playbook.md) §"PER-CHAIN SEED PR" + §"PARITY-CUBE FOLD-IN PR".
- 3 legacy bugs (dbt#4567 arbitrum / #4568 avalanche+polygon / #4569 sei) **stay open as tracking issues — no legacy-side implementation fix in Phase 2.** Parity surface is corrected; legacy remains buggy on those axes by design.

---

## 2026-05-14 — Fork B locked: B1 (legacy dim as one-time seed input)

**Ratified by:** Chris
**Lens(es):** Bolton Lens 2 + Joanna Lens 3 + Peter Lens 1
**Impact:** seed-PR migration sweeps `fact_<chain>_stablecoin_premint_addresses` + `bridge_addresses` (17 chains per Joanna Lens 3) into nextgen `protocol_contracts_seed.csv`.
**Reference docs:** [`synthesis/next_steps.md`](synthesis/next_steps.md) §1 Fork B; [`nextgen_architecture/option_x_recommendation.md`](nextgen_architecture/option_x_recommendation.md) Part 1
**Implementation status:** awaits dispatch

### Decision

Fork B resolves to **Option B1 (legacy dim as one-time seed input)** — fast bootstrap that captures legacy's existing coverage in one sweep. Option B2 (scratch-curate nextgen-native) is documented as the future-state path ("legacy is our universe right now"); B3 hybrid is functionally absorbed into B1 since Fork A=F already implements fix-on-fold-in for the known asymmetries during migration.

### Rationale

"Legacy is our universe right now" — per ratified design. The 19 legacy dim entries (17 chains, 19 (chain, table) pairs per Joanna Lens 3 §1) represent the existing universe of premint/bridge addresses. Bulk migration captures that coverage; scratch-curation is the long-term steady-state but not the bootstrap path.

### Implementation

- Per-chain seed PRs per [`rollout_playbook.md`](rollout_playbook.md) §"PER-CHAIN SEED PR". ETH first (Phase 1), then chain-by-chain sweep (Phase 1a).
- Each row reclassified to `contract_type='treasury'` + appropriate `contract_subtype` per the umbrella mapping (see Fork C below).

---

## 2026-05-14 — Fork C locked: C5 (refined two-tier umbrella)

**Ratified by:** Chris (ratify + ratify schema-near-data principle)
**Lens(es):** Bolton Lens 2 + Peter Lens 1 + cross-VM consumer-predicate audit
**Impact:** schema enum already supports the umbrella pattern; consumer-flag rename + 'premint' legacy-backward-compat note land in implementation PR.
**Reference docs:** [`synthesis/next_steps.md`](synthesis/next_steps.md) §1 Fork C; [`nextgen_architecture/treasury_premint_semantic_alignment.md`](nextgen_architecture/treasury_premint_semantic_alignment.md); [`nextgen_architecture/rename_history_audit_pending.md`](nextgen_architecture/rename_history_audit_pending.md); [`. /. /models/dimensions/protocol_contracts/README.md`](. /. /models/dimensions/protocol_contracts/README.md) §"Treasury/Bridge/Peg-Stability-Mechanism Umbrella for Parity Logic" (this PR)
**Implementation status:** schema unchanged this PR; consumer-flag rename in follow-up parity-cube fold-in PR

### Decision

Fork C resolves to **Option C5 (refined two-tier umbrella ALREADY in schema)**:

- `contract_type` umbrella values for parity logic: `'treasury'`, `'bridge'`, `'peg_stability_mechanism'` as peer first-class. The peg_stability_mechanism category earned first-class status because algorithmic supply management is semantically distinct from passive reserve / bridge holding.
- `contract_subtype` captures implementation-specific values per umbrella: `reserve` / `primary_reserve` / `minter` / `protocol_owned_liquidity` under `treasury`; `wormhole` / `layerzero_oft` / `circle_cctp` / `stargate` / `axelar` under `bridge`.
- `'premint'` **kept in `contract_type` enum** as legacy backward-compat. Inline schema comment marks it as legacy term — new entries use `'treasury'` + appropriate `contract_subtype`.
- Consumer flag `is_reserve_address` **renamed to `is_circulating`** with case flipped to positive (TRUE = normal circulating supply; FALSE = excluded for parity logic).

### Rationale

The schema already encodes the umbrella pattern via `contract_type` + `contract_subtype` — per [`. /. /models/dimensions/protocol_contracts/README.md`](. /. /models/dimensions/protocol_contracts/README.md) existing structure. No schema-enum change needed. The Peter A1 grep gate from `rename_history_audit_pending.md` is no longer blocking — Chris's ratify directly resolves the terminology question: keep `'premint'` for backward-compat, treat `'treasury'` + subtype as the canonical pattern.

`is_circulating` (positive-case flag) reads more naturally in downstream consumer SQL than the negative `is_reserve_address`. Aligns with the typical filter shape `WHERE is_circulating = TRUE`.

### Implementation

- Schema enum stays unchanged (this PR documents the pattern; no SQL change).
- Consumer flag rename `is_reserve_address` → `is_circulating` lands in the parity-cube fold-in PR (per [`rollout_playbook.md`](rollout_playbook.md) §"PARITY-CUBE FOLD-IN PR").
- 'premint' deprecation: inline schema comment update in `gold/schema.yml` (same PR or follow-up).

---

## 2026-05-14 — Fork D locked: D1 (ETH-only first; Phase 1a follows uniformly)

**Ratified by:** Chris
**Lens(es):** Bolton + Peter sequencing leans
**Impact:** Phase 1 = ETH-only. Arbitrum + 15 other chains follow in Phase 1a per the same playbook pattern.
**Reference docs:** [`synthesis/next_steps.md`](synthesis/next_steps.md) §1 Fork D; [`rollout_playbook.md`](rollout_playbook.md) §"PER-CHAIN SEED PR"
**Implementation status:** awaits Phase 1 dispatch

### Decision

Fork D resolves to **Option D1 (ETH-only first)**. Arbitrum's $3.75B fake-supply asymmetry (dbt#4567) is captured in Phase 1a as the first follow-up chain, NOT bundled into Phase 1 (which would scope-creep the first cut). The other 15 chains follow Phase 1a uniformly per the rollout playbook.

### Rationale

Tightest blast radius for Phase 1; ETH is the densest dim surface (17 premint + 9 bridge rows on ETH alone, the bulk of the 17-chain universe per Joanna Lens 3 inventory). Phase 1 lessons inform the Phase 1a sequencing.

### Implementation

- Phase 1: ETH seed PR + parity-cube fold-in PR per [`rollout_playbook.md`](rollout_playbook.md).
- Phase 1a: chain-by-chain seed PRs (arbitrum first for the $3.75B impact, then the 15 others in row-count-descending order or operator preference).
- Phase 2 (future): scratch-curated nextgen-native maintenance per Fork B's future-state.

---

## Playbook format ratification

**Per ratified design:** the per-chain rollout playbook is **markdown first** ([`rollout_playbook.md`](rollout_playbook.md)). Promote to a `/skill` once ETH + Phase 1a have proven the sequence empirically.
