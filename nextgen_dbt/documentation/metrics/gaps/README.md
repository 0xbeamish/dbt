> **📍 Scope note:** This document is part of the legacy→parity audit (Phase 2 context). The **current ratified production-flavor design** lives at [`../flavors/`](../flavors/) — start there for the canonical view. Navigation: [`../INDEX.md`](../INDEX.md). Summary: parity ≡ legacy `_all` filter recreation; nextgen `_raw` is a new unfiltered cut; **we ship both `_raw` + `_scrubbed`**. `_artemis` and `_p2p` are marked for retirement from QH/production consumption (legacy facts retained for historical reference). Related PRs: #4724 (D1), #4727 (bootstrap), #4733 (flavor docs), #4731 (skill). See [`../sunset_decisions_log.md`](../sunset_decisions_log.md) for chronological ratifications.

---

# Gaps Index

Architectural gaps in the nextgen metrics-mart — what's missing today, why it's not yet built, and the path to closing it. Each entry is a single gap. Pages are short and forward-looking: "we know this is missing, here's the shape of the fix, here's what's blocking it."

These are *architectural* gaps — known holes in production cube coverage or methodology surface area. Per-chain data quality issues live elsewhere (in `../legacy_methodology/asymmetries_verified.md` for legacy-side; in `../nextgen_architecture/data_coverage_gaps.md` for nextgen-side; in GitHub issues for fix-tracking).

## Convention

Every gap page follows the same shape:

1. **Title + 1-line description** — what's missing.
2. **Why not yet** — the blocking dependency or sequencing decision that explains why this isn't built today. Cite Chris/Lumbergh ratify messages or planning docs where applicable.
3. **Path to resolve** — concrete next steps. What cube/macro/dim needs to land first. What the resulting deliverable looks like (file path + column shape).
4. **Tracking** — GitHub issue link if one exists, or "tracking-only" if scoped but not actioned. Phase 3 candidates should reference the Phase 3 planning doc when it lands.
5. **Cross-refs** — affected metric definition pages in `../definitions/`, related planning docs, related decision-log entries.

## Pages

| Gap | File |
|---|---|
| No nextgen p2p production cube | [nextgen_p2p_cube.md](nextgen_p2p_cube.md) |
| No nextgen artemis-labeled cube | [nextgen_artemis_cube.md](nextgen_artemis_cube.md) |
| No dedicated tokenholder_count cube | [dedicated_tokenholder_count_cube.md](dedicated_tokenholder_count_cube.md) |
| No chain-grain p2p / artemis rollups | [chain_grain_p2p_artemis_rollups.md](chain_grain_p2p_artemis_rollups.md) |
| Non-ETH active-window investigation paused | [non_eth_active_window_investigation.md](non_eth_active_window_investigation.md) |
| Open legacy bug fixes (#4567 / #4568 / #4569) | [legacy_bug_fixes_open.md](legacy_bug_fixes_open.md) |

## How to add a new gap entry

1. Confirm the gap is architectural — a missing cube, a missing dim integration, a missing methodology layer. Per-chain bad-data findings belong in `legacy_methodology/asymmetries_verified.md` (legacy) or `nextgen_architecture/data_coverage_gaps.md` (nextgen).
2. State the gap in one line. If you can't, the gap is probably actually multiple gaps — split them.
3. Write the "why not yet" with a *concrete* reason. "Waiting on labels integration" + name the labels integration. "Phase 3 candidate" + name the planning doc once it lands.
4. Write the "path to resolve" with file paths and column shapes. A reviewer reading the entry should know what file would change and what would land in it.
5. Cross-ref the definitions page that points back here, and update that page's Status section to "TBD — gap" with a link.

## See also

- [../definitions/](../definitions/) — per-metric pages; the "Status: TBD — gap" entries point back into this subtree.
- [../rollout_playbook.md](../rollout_playbook.md) — sequencing forecast for closing gaps.
- [../synthesis/next_steps.md](../synthesis/next_steps.md) — broader synthesis of upcoming work.
- [../decisions_log.md](../decisions_log.md) — Fork A/B/C/D/F decisions that bound which gaps are in/out of scope.
