# Phase 4 sequencing — composite FK + multi-bridge before multi-VM extension

**Ratified:** 2026-05-19
**Status:** Implemented (composite FK + NEARVM merged; SVM + XRPL pending Chris ratifies)
**PR(s):** #4813 (NEARVM extension), #4814 (composite FK), follow-ups pending
**Related:** [Phase 1 junction crosswalk schema](2026-05-19-phase1-junction-crosswalk-schema.md), [Phase 4 composite FK warn-then-error](2026-05-19-phase4-composite-fk-warn-then-error.md), [Phase 4 NEARVM extension](2026-05-19-phase4-nearvm-extension.md), [Path A regen sequencing](2026-05-19-path-a-regen-sequencing.md)

## Decision

Phase 4 splits the original "multi-bridge backfill + multi-VM extension" scope into a
**middleground sequencing** that lands the cheapest, lowest-risk pieces first:

1. **Composite (chain, contract_address) FK enforcement on the crosswalk** — PR #4814.
   Closes the structural false-positive-permissive gap on the existing single-column
   `relationships_where` tests (which pass whenever any chain hosts the same hex string
   for that address). Bronze-derivation-only change; no data movement.
2. **NEARVM extension** — PR #4813. Smallest design surface among the non-EVM VMs;
   existing v1 vocabulary covers all known stablecoin semantics; no new
   `relationship_type` values required.
3. **Multi-bridge EVM backfill (Joanna's prescope)** — adds Wormhole / CCTP /
   LayerZero / Maker Multi-Collateral starter rows. Additive seed work; reviewer
   ergonomics improve with composite FK already in place from step 1.
4. **SVM extension** — BLOCKED on Chris program-grain ratify (design doc §8 Q10).
5. **XRPL extension** — BLOCKED on synthesized-NK ratify (design doc §2.C) +
   PR #4340 (XRPL seed expansion prerequisite).

The 1-2-3 sequence is **parallel-safe**: composite FK (1) and NEARVM (2) touch
disjoint files; multi-bridge backfill (3) is purely additive seed-row work.
SVM + XRPL (4 + 5) are explicitly Chris-gated.

## Rationale

**Composite FK first** because:

- **Pre-existing audit gap.** The legacy single-column `relationships_where` tests
  on `linked_token_address` produce 17 false-positive WARN lines from SVM/TON
  case-mismatch (legacy test is case-sensitive; crosswalk seed uses lowercase, dim
  preserves case). Composite FK on the lower-cased surrogate
  `artemis_protocol_contract_id` resolves all 17 correctly.
- **Empirical PROD validation.** 0 + 0 composite-FK orphans against the current PROD
  dim slice. The fence is solid for the existing universe.
- **Phase 4 reviewer ergonomics.** Multi-bridge backfill rows are easier to review
  when reviewers can rely on FK enforcement to catch `linked_chain` mistakes
  automatically, rather than verifying chain correctness manually.

**NEARVM second** because:

- **Smallest design surface.** NEAR address shape is lowercase canonical (same as EVM);
  existing vocabulary (4-value enum) stretches; no new design questions to answer.
- **Empirical signal.** Omni Bridge (`omft.near`) has ~1.6B+ USDT/USDC/DAI volume in
  the last 60 days; Rainbow Bridge (`factory.bridge.near`) retains historical wrapped
  supply. Real coverage gaps; high-value Phase 4 ship.
- **Proves the multi-VM pattern.** Validates that the crosswalk anti-join shape
  generalizes across VM domains without schema reopen — useful precedent for the
  Chris-gated SVM + XRPL extensions.

**SVM + XRPL gated** because:

- **SVM program-grain decision.** §8 Q10 lean is program-grain (analyst-facing
  semantic, mirrors EVM bridge pattern). If the ratify lands the other way
  (ATA-grain), the crosswalk schema gains a column — that's a Phase 1 reopen, not
  Phase 4 work. Worth Chris's explicit ratify before any SVM rows land.
- **XRPL natural-key shape.** XRPL has no token contracts; tokens are IOUs identified
  by `(issuer_account, currency_code)`. The current NK `(chain, contract_address)`
  cannot disambiguate two currencies issued by the same account. Three options laid
  out in §5.B of the multi-VM prescope; lean: synthesize
  `contract_address = '<issuer>|<currency_code>'` at bronze, preserving the global NK
  shape. Either way: needs Chris ratify before implementation.
- **PR #4340 (XRPL seed expansion).** Independent XRPL seed work; prerequisite for
  XRPL Phase 4 crosswalk extension to have rows to anti-join against.

## Alternatives considered

- **Original scope — composite FK + multi-bridge + all-VM extension in one Phase 4
  landing.** Rejected — too much scope creep; reviewer overload; mixes mechanical
  (composite FK) with semantic (multi-VM grain questions) changes that need separate
  ratifies.
- **Defer composite FK to Phase 5.** Rejected — the audit gap is real and visible
  today (17 false-positive WARNs in CI). Earlier landing reduces noise + accelerates
  the warn→error severity flip.
- **Strict sequential Phase 4 (composite FK → multi-bridge → NEARVM → SVM → XRPL,
  serial PRs).** Rejected — composite FK + NEARVM touch disjoint files and can run
  in parallel. Wall-time win from parallelization.

## Implementation

| Phase 4 step | PR | Status | Blocker |
|---|---|---|---|
| Composite FK enforcement | #4814 | MERGED | None |
| NEARVM extension | #4813 | MERGED | None |
| Multi-bridge EVM backfill | TBD | PENDING | None (composite FK + NEARVM landed) |
| SVM extension | TBD | BLOCKED | Chris program-grain ratify (§8 Q10) |
| XRPL extension | TBD | BLOCKED | Chris synthesized-NK ratify (§2.C) + PR #4340 |

Phase 4 estimated wall-time (semantic + crosswalk migration only — does not include
Peter composite-FK harden or Joanna multi-bridge audit): **7-10 working days**,
distributed across 3-4 PRs per non-EVM domain.

## Notes / Caveats

- **The 17 SVM/TON case-mismatch orphans surfaced by the legacy single-col test are
  NOT real coverage gaps** — they resolve correctly under composite FK via the
  lower-cased surrogate. This decoupled the severity-flip follow-up from the multi-VM
  extension landing: composite FK at `severity=warn` from #4814's merge means
  multi-bridge backfill is unblocked sooner than the original prescope sequencing
  framed.
- **No schema reopen** if XRPL synthesized-NK is ratified and SVM stays program-grain.
  Both decisions stay at `(chain, contract_address)` global NK; only the bronze-layer
  derivation for XRPL needs to construct the synthesized address. If either decision
  flips, the crosswalk schema gains a column — that's a Phase 1 reopen.
- **Cross-VM scheduling implicit ordering.** Crosswalk dim job runs before per-VM
  consumer jobs by cron-time order. Flag for explicit `deps=` promotion if Phase 4
  multi-VM rollout surfaces scheduling pressure.
