> **📍 Scope note:** This document is part of the legacy→parity audit (Phase 2 context). The **current ratified production-flavor design** lives at [`../flavors/`](../flavors/) — start there for the canonical view. Navigation: [`../INDEX.md`](../INDEX.md). Summary: parity ≡ legacy `_all` filter recreation; nextgen `_observed` is the unfiltered cut; **we ship both `_observed` + `_filtered`**. `_artemis` and `_p2p` are marked for retirement from QH/production consumption (legacy facts retained on disk for historical reference). Related PRs: #4724 (D1), #4727 (bootstrap), #4733 (flavor docs), #4731 (skill). See [`../sunset_decisions_log.md`](../sunset_decisions_log.md) for chronological ratifications.

---

# Definitions Index

This subtree documents each stablecoin metric we surface end-to-end — what it means, how legacy computes it, how nextgen computes it, and whether the two agree under current methodology.

Each page is a single metric. Pages are short, code-anchored, and stable across reorganizations (consume them by name, not by path).

## Convention

Every metric page follows the same shape:

1. **Title + 1-line definition** — what the metric means semantically.
2. **Legacy** — macro/model path, line range, and a verbatim 5–10 LOC snippet of the load-bearing predicate. Sourced from the live macro on `main` at the time of writing.
3. **Nextgen** — cube/view path, line range, and how it computes the equivalent metric. Where applicable, also lists the parity sibling (the cube that applies legacy methodology over the nextgen substrate for cent-perfect comparison).
4. **Drift expectation** — what gap (if any) we expect between legacy and nextgen under the current methodology. Cites empirical numbers where they exist (Joanna decomp, Lens 1 asymmetries verified).
5. **Status** — one of:
   - `Phase 1 covered` — cent-perfect parity or within ratified band. Methodology converged.
   - `Phase 2 covered` — Fork F applied; legacy methodology mirrored on nextgen substrate via parity cube. Comparison signal active.
   - `TBD — gap` — no nextgen production cube yet; pointer to the entry in `../gaps/`.
6. **Cross-refs** — relevant cubes, macros, comparison views, and the section of `../rollout_playbook.md` that governs the metric's rollout sequencing.

## Pages

| Metric | File |
|---|---|
| `stablecoin_transfer_volume_all` | [transfer_volume_all.md](transfer_volume_all.md) |
| `stablecoin_supply` | [supply.md](supply.md) |
| `stablecoin_tokenholder_count` | [tokenholder_count.md](tokenholder_count.md) |
| `stablecoin_dau` | [dau.md](dau.md) |
| `stablecoin_daily_txns` | [daily_txns.md](daily_txns.md) |

> **Note:** the `stablecoin_transfer_volume_p2p` and `stablecoin_transfer_volume_artemis` per-metric definition pages were removed during the post-#5066 / #5051 metrics-refactor cleanup. The `_p2p` and `_artemis` pipeline arms are sunset entirely from nextgen consumption per Erlich synthesis C1.1 — the `_raw` + `_scrubbed` flavor pair on the wide-cube design supersedes both. The metric-name strings remain active as keys in `contracts/metrics_parity_index.yml` + `contracts/validation_thresholds.yml` for legacy comparison. Sunset rationale: [`../sunset_decisions_log.md`](../sunset_decisions_log.md). 3-arm framework: [`../pipeline_arms.md`](../pipeline_arms.md).

## How to add a new metric definition

1. Identify the legacy source-of-truth — the macro or model that defines the metric for the legacy pipeline. For stablecoin metrics, that's typically one of `macros/stablecoins/stablecoin_metrics_*.sql`. Pin the exact path + line range; copy the load-bearing predicate as a verbatim snippet (no paraphrasing).
2. Identify the nextgen cube that surfaces the same column. If one doesn't exist yet, the page is a pointer to `../gaps/` rather than a parity statement.
3. Walk the parity arm. For a Phase 2-covered metric, there's a `parity_*` sibling cube applying legacy methodology over the nextgen substrate. Cite the predicate it adds (e.g., Fork F CASE-WHEN on `is_circulating_for_this_token`).
4. State the drift expectation in numerics where possible. "Within parity band" is fine if ratified; "gap unknown" is fine for TBD. Hand-wavy "should be close" is not.
5. Cross-ref the `rollout_playbook.md` section that governs the metric's sequencing — `§F` (Fork F), `§A` (seed reclassification), etc.

## See also

- [../rollout_playbook.md](../rollout_playbook.md) — playbook for ETH-first rollout sequencing.
- [../legacy_methodology/](../legacy_methodology/) — per-chain legacy methodology reference (Lens 1 archaeology).
- [../gaps/](../gaps/) — architectural gaps documented separately.
- [../decisions_log.md](../decisions_log.md) — Fork A/B/C/D/F decisions log.
