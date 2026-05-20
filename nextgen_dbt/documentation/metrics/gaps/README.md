> **📍 Scope note:** This document is part of the legacy→parity audit (Phase 2 context). The **current ratified production-flavor design** lives at [`../flavors/`](../flavors/) — start there for the canonical view. Navigation: [`../INDEX.md`](../INDEX.md). Summary: parity ≡ legacy `_all` filter recreation; nextgen `_raw` is a new unfiltered cut; **we ship both `_raw` + `_scrubbed`**. `_artemis` and `_p2p` are marked for retirement from QH/production consumption (legacy facts retained for historical reference). Related PRs: #4724 (D1), #4727 (bootstrap), #4733 (flavor docs), #4731 (skill). See [`../sunset_decisions_log.md`](../sunset_decisions_log.md) for chronological ratifications.

---

# Gaps Index

Architectural gaps and superseded gap investigations in the nextgen metrics-mart.

**Route forward:** the ratified flavor plan is `_raw` + `_scrubbed`. `_scrubbed` mirrors legacy `_all`; `_p2p` and `_artemis` are **not** active nextgen build targets and should sunset from QH / production metric consumption. The `_p2p` and `_artemis` pages remain in this folder as historical methodology references: they explain what those legacy arms were, where they lived, and what a rebuild would have required if that path were ever re-ratified.

Active gaps are known holes in the `_raw` / `_scrubbed` route. Superseded gaps are intentionally preserved for context but are not part of the planned implementation path. Per-chain data quality issues live elsewhere (in `../legacy_methodology/asymmetries_verified.md` for legacy-side; in `../nextgen_architecture/data_coverage_gaps.md` for nextgen-side; in GitHub issues for fix-tracking).

## Convention

Active gap pages follow this shape:

1. **Title + 1-line description** — what's missing.
2. **Why not yet** — the blocking dependency or sequencing decision that explains why this isn't built today. Cite Chris/Lumbergh ratify messages or planning docs where applicable.
3. **Path to resolve** — concrete next steps. What cube/macro/dim needs to land first. What the resulting deliverable looks like (file path + column shape).
4. **Tracking** — GitHub issue link if one exists, or "tracking-only" if scoped but not actioned. Phase 3 candidates should reference the Phase 3 planning doc when it lands.
5. **Cross-refs** — affected metric definition pages in `../definitions/`, related planning docs, related decision-log entries.

Superseded gap pages must instead say so at the top, preserve the historical methodology, and state explicitly that the current plan is no nextgen `_p2p` / `_artemis` cube unless a future ratify reverses the sunset decision.

## Pages

| Status | Entry | File |
|---|---|---|
| Superseded reference | Historical no-nextgen-p2p-cube investigation | [nextgen_p2p_cube.md](nextgen_p2p_cube.md) |
| Superseded reference | Historical no-nextgen-artemis-cube investigation | [nextgen_artemis_cube.md](nextgen_artemis_cube.md) |
| Active / evaluate against `_raw` + `_scrubbed` | No dedicated tokenholder_count cube | [dedicated_tokenholder_count_cube.md](dedicated_tokenholder_count_cube.md) |
| Superseded reference | Historical chain-grain p2p / artemis rollup investigation | [chain_grain_p2p_artemis_rollups.md](chain_grain_p2p_artemis_rollups.md) |
| Active / paused | Non-ETH active-window investigation paused | [non_eth_active_window_investigation.md](non_eth_active_window_investigation.md) |
| Active / legacy cleanup | Open legacy bug fixes (#4567 / #4568 / #4569) | [legacy_bug_fixes_open.md](legacy_bug_fixes_open.md) |
| Active / methodology | Legacy balance source visibility — parity-debug traceability per chain | [legacy_balance_source_visibility.md](legacy_balance_source_visibility.md) |
| Active / finding | EURT/IDRT/USDX holder count parity — crosswalk gap on EURT (fix scoped) | [qh_shape1_holder_count_investigation.md](qh_shape1_holder_count_investigation.md) |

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
