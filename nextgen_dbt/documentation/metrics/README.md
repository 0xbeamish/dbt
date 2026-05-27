> **📍 Scope note:** This document is part of the legacy→parity audit (Phase 2 context). The **current ratified production-flavor design** lives at [`flavors/`](flavors/) — start there for the canonical view. Navigation: [`INDEX.md`](INDEX.md). Summary: parity ≡ legacy `_all` filter recreation; nextgen `_observed` is the unfiltered cut; **we ship both `_observed` + `_filtered`**. `_artemis` and `_p2p` are marked for retirement from QH/production consumption (legacy facts retained for historical reference). Related PRs: #4724 (D1), #4727 (bootstrap), #4733 (flavor docs), #4731 (skill). See [`sunset_decisions_log.md`](sunset_decisions_log.md) for chronological ratifications.

---

# Metrics Validation — North Star Reference

**Purpose:** the authoritative reference for the legacy → parity → nextgen-new methodology audit. Per Chris's ratify: "This document will be our north star thru next phases of seeking parity."

**Designed for ongoing teammate additions, not a one-shot snapshot.** New lens findings layer in via follow-up commits to this directory. Synthesis lives in `synthesis/`; ratified decisions in `decisions_log.md` (append-only).

---

## Why this doc exists

Phase 1 of the parity work (closed via PR #4516 + the canonical retire-flag pattern) addressed the universal-filter-chain bug in `parity_agg_daily_evm_token_transfer_metrics`. Phase 2 (this audit, dbt #4561) addresses a deeper question: **what is "legacy methodology" actually doing, per chain, per metric?** Joanna's USDe row-level trace surfaced a structural drift driver — premint addresses — that legacy treats as mint/burn but nextgen treats as contract-mediated transfers. Four parallel lenses investigated this independently:

- **Lens 1 — Legacy archaeology (Peter):** what does the legacy SQL actually do? Where are the dim tables? What's the per-chain dispatch?
- **Lens 2 — Nextgen architecture (Bolton):** does `gold_protocol_contracts` have the fields + rows to represent the legacy semantic?
- **Lens 3 — Cross-chain anchor case (Joanna):** does the USDe pattern generalize? Which (chain, peg) pairs need the same fix?
- **Lens 4 — Implementation path (Samir):** what's the minimal cube-shape change to fold the legacy methodology into parity cubes?

This doc captures all four lenses + their cross-fleet synthesis + the eventual decisions log.

---

## Navigation

| Section | Purpose | Lens | Status |
|---|---|---|---|
| `legacy_methodology/` | What legacy does — the methodology paragraph + per-metric impact + per-chain dispatch | Lens 1 (Peter) | REFERENCE — filled; retained for legacy-arm archaeology |
| `dim_tables_by_chain/` | Per-chain dim-table file references — premint + bridge addresses, file:line citations + row counts | Lens 1 + 3 (Peter + Joanna) | REFERENCE — filled where known; use as operational inventory |
| `nextgen_architecture/` | What nextgen has — schema, data coverage gaps, recommended Option X fix | Lens 2 (Bolton) | **DONE** |
| `cross_chain_anchor/` | Empirical drift correlation + USDe/crvUSD/USDT-eth findings + chain inventory | Lens 3 (Joanna) | REFERENCE — filled empirical anchors |
| `implementation_path/` | Minimal parity-cube fix shape + ingestion lane + rollout sequencing | Lens 4 (Samir) | HISTORICAL — Phase 2 parity path; superseded by `flavors/` for production route |
| `synthesis/` | Cross-lens synthesis + open questions + implementation dispatch | Lumbergh + Chris | MIXED — retained historical synthesis; see `INDEX.md` first |
| `decisions_log.md` | Append-only log of ratified decisions | All | REFERENCE — broader parity-audit decisions |

---

## Status board

| Lens | Doc-fold-in status |
|---|---|
| Lens 1 (Peter) | FILLED — legacy methodology and per-chain dim inventory retained as reference |
| Lens 2 (Bolton) | **DONE this PR** — full content + code refs at `nextgen_architecture/` |
| Lens 3 (Joanna) | FILLED — empirical anchors retained as reference |
| Lens 4 (Samir) | FILLED / HISTORICAL — useful for Phase 2 parity context, not the active flavor route |
| Synthesis | MIXED — historical synthesis retained; active route forward lives in `flavors/` |

---

## Authoring conventions

Every file in this directory must include:

1. **Title + 1-line purpose** at the top.
2. **Source attribution** — which lens / which dispatch / which BOTREPORT this content came from.
3. **Code refs** in the form `path/to/file.sql:LINE_START-LINE_END` — clickable in editors.
4. **Snippets pulled directly from source SQL** (5-15 lines each, with sufficient context for the reader to understand the surrounding code).
5. **File-of-record links** — relative paths to the dbt source files this doc references (e.g., `../../models/dimensions/protocol_contracts/gold/gold_protocol_contracts.sql`).
6. **Cross-references** to related sections (e.g., "see `legacy_methodology/asymmetries_verified.md` for verification status").

When a teammate fills a `PLACEHOLDER.md` stub:

- Replace the stub content; don't leave the original CTAs as comments.
- Keep the section headings the stub provides (they define the structure across lenses).
- Add code refs in the required format.
- Surface any structural concerns up to Lumbergh — better to right-shape early than refactor a sprawling reference doc.

---

## Cross-links

- Parent issue: **dbt#4561** (Phase 2 multi-lens audit)
- Related: gokustats#5562 (`dbt_parity` double-fire), gokustats#5564 (active-window hypothesis)
- Phase 1 close: PR #4516 (Shape 2 parity-cube fix)

---

## Doc lifecycle

1. **Seed PR (this PR):** structure + Bolton Lens 2 content + PLACEHOLDER stubs.
2. **Lens 1 fold-in (next):** Peter transcribes + cites code refs into `legacy_methodology/` + per-chain dim refs in `dim_tables_by_chain/ethereum.md` + the per-chain stubs.
3. **Lens 3 fold-in:** Joanna transcribes into `cross_chain_anchor/` + completes per-chain `dim_tables_by_chain/` stubs.
4. **Lens 4 fold-in:** Samir transcribes into `implementation_path/` after his lens lands.
5. **Synthesis fold-in:** Lumbergh + Chris cross-lens synthesis lands in `synthesis/`.
6. **Decisions log:** ratified decisions append to `decisions_log.md` as Chris ratifies each.

All follow-up commits to this directory go through the same dbt repo PR workflow — clean ribbon, single doc surface, append-only structure.
