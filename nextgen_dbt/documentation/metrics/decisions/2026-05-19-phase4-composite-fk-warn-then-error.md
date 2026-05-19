# Phase 4 — Composite (chain, contract_address) FK enforcement, warn-then-error

**Ratified:** 2026-05-19
**Status:** Implemented (MERGED at `severity=warn`; severity-flip follow-up pending soak window)
**PR(s):** #4814 (composite FK enforcement); referenced issue #4798
**Related:** [Phase 1 junction crosswalk schema](2026-05-19-phase1-junction-crosswalk-schema.md), [Phase 4 sequencing middleground](2026-05-19-phase4-sequencing-middleground.md)

## Decision

Add **composite-FK enforcement** on `gold_protocol_contracts_token_relationships` keyed
on both `(chain, contract_address)` and `(linked_chain, linked_token_address)`. Two new
columns at the bronze layer surface through silver + gold:

| Endpoint | Derived column | Construction |
|---|---|---|
| Address side | `contract_artemis_protocol_contract_id` | `concat(contract_artemis_chain_id, ':', lower(contract_address))` |
| Linked-token side | `linked_artemis_protocol_contract_id` | `concat(linked_artemis_chain_id, ':', lower(linked_token_address))` |

Both columns are **byte-equal** to `gold_protocol_contracts.artemis_protocol_contract_id`
(the dim's own composite surrogate, constructed identically in `bronze_protocol_contracts`).
Standard `dbt_utils.relationships_where` tests in `gold/schema.yml` key on the dim's
surrogate (filtered to `is_current = true`) — no custom singular SQL needed; reuses
existing test infrastructure.

**Severity policy: `warn` at landing, `error` after soak window.** Both new
`relationships` tests ship at `severity=warn` for safe transit. A one-line follow-up PR
flips both to `severity=error` after a clean PROD soak confirms steady state.

## Rationale

**Why composite FK over single-column FK:**

Empirical PROD inspection (2026-05-19) confirmed the issue #4798 hypothesis:

- **18 distinct `contract_address` hex strings** appear on 2-6 chains each in
  `gold_protocol_contracts WHERE is_current = TRUE`.
- The deterministic-deployment address `0x00000000efe302beaa2b3e6e1b18d08d69a9012a`
  alone is hosted on 6 chains (ethereum, polygon, avalanche, mantle, monad, katana).
  Crosswalk references it on katana and polygon — single-column FK on
  `linked_token_address` matches the dim on all 6 chains, including 5 wrong ones.
- Under single-column FK a crosswalk row claiming the wrong `linked_chain` for any of
  these 18 addresses would silently pass; under composite FK it fires.

**Why `warn` first, then `error`:**

Empirical orphan counts at PR-validation time (2026-05-19, against PROD):

| Test | Orphan count | Notes |
|---|---:|---|
| Legacy single-col `linked_token_address` (case-sensitive, existing) | **17** | False-positive: case-mismatch on SVM (16) + TON (1) seed addresses vs dim case-preserved addresses. Pre-existing; unchanged by this PR. |
| New composite-FK address-side | **0** | Clean against current PROD dim slice. |
| New composite-FK linked-side | **0** | Clean against current PROD dim slice. The 17 case-mismatch SVM/TON addresses resolve correctly via the lower-cased surrogate. |

Severity=warn rationale despite the clean PROD count:

- **Dev mirror lag.** `_DEV` mirrors are refreshed daily; can briefly show transient
  orphans when bronze rebuilds before the next dim refresh (validated: dev showed
  2 address-side + 3 linked-side composite orphans on SEI/TRON addresses that PROD
  has dim coverage for).
- **New-crosswalk-row windows.** Multi-bridge backfill iteration may temporarily land
  crosswalk rows ahead of their dim rows; `severity=warn` surfaces those without
  hard-failing CI.
- **One-line severity flip** is a trivial follow-up PR after a clean PROD soak window.

**Why case-discipline `unconditional lower()` on the surrogate-targeting columns:**

The dim's surrogate uses unconditional `lower()` on the address — **even on
case-sensitive VMs (SVM / XRPL / TVM / STELLAR / TON)** — for MERGE stability. The
crosswalk's new composite-FK columns mirror that unconditional `lower()` to match the
dim's surrogate byte-for-byte. The visible `contract_address` / `linked_token_address`
columns on the crosswalk still preserve case for those VMs (matching the dim's visible
column behavior); only the surrogate-targeting columns lower-case. Documented in the
per-dim guidance addendum included in this PR.

## Alternatives considered

- **`severity=error` from day 1 with `from_condition: "linked_chain NOT IN
  ('solana','ton')"` allowlist.** Rejected — allowlist would need a cleanup PR to
  remove. Empirically the 17 case-mismatch orphans are not real coverage gaps;
  allowlisting would mask the composite FK's correctness gain on those addresses.
- **Drop the legacy single-column `relationships_where` tests in this same PR.**
  Leaning toward yes (the legacy linked-side test fires 17 false-positives that the
  new composite-FK test resolves correctly), but kept pending review for trace
  continuity until the severity-flip PR.
- **Surface the composite-FK columns on `vw_protocol_contracts_token_relationships_enriched`.**
  Considered for analyst ergonomics — additive +4 LOC view change + 2 schema.yml entries.
  Lean: yes, follow-up PR.
- **Custom singular SQL test instead of `dbt_utils.relationships_where`.** Rejected —
  the standard `relationships_where` test pattern with the composite surrogate as the
  FK column reuses existing infrastructure; custom SQL would diverge from the
  prevailing test idiom across the protocol_contracts subtree.

## Implementation

| Surface | Change | Impact on consumers |
|---|---|---|
| `bronze_protocol_contracts_token_relationships.sql` | +2 derived columns (composite-FK construction mirrors the dim's own bronze derivation — unconditional `lower()` on the address to byte-match the dim's surrogate) | None — additive |
| `silver_protocol_contracts_token_relationships.sql` | Pass-through of the 2 new columns | None — additive |
| `gold_protocol_contracts_token_relationships.sql` | Pass-through of the 2 new columns | None — additive |
| `bronze/silver/gold/schema.yml` | Column docs + `not_null` tests + 2 `dbt_utils.relationships_where` composite-FK tests at `severity=warn` (with `to_condition: "is_current = true"` on the dim) | New tests, both warn |
| `models/dimensions/protocol_contracts/CLAUDE.md` | Composite-FK rationale addendum (why materialize, case-discipline rule, surrogate-key hazard envelope) | Documentation only |

Downstream consumer views (`vw_evm_*_enriched`, `vw_movevm_*_enriched`,
`vw_tvm_*_enriched`, `vw_protocol_contracts_token_relationships_enriched`) already
JOIN by `(artemis_chain_id, contract_address)` composite — this PR codifies via tests
what the JOINs already require. **Zero behavior change.**

No data movement — gold is a view; bronze + silver are incremental MERGEs over the
existing 68-row crosswalk.

**Pre-merge invariants validated:**

- `dbt parse --project-dir nextgen_dbt` — clean.
- `dbt compile --project-dir nextgen_dbt --select +gold_protocol_contracts_token_relationships --target dev` — clean.
- `dbt build` on the medallion subtree — `PASS=64 WARN=3 ERROR=0 SKIP=0 NO-OP=0 TOTAL=67`.
- `dbt test --select gold_protocol_contracts_token_relationships --target dev` — both
  new composite-FK tests fire as expected at `severity=warn`.
- Direct PROD read-only inspection via `dbt show --inline` — confirmed 0 + 0
  composite-FK orphans against current PROD dim slice.

## Notes / Caveats

- **The 17 case-mismatch SVM/TON addresses are NOT real coverage gaps under composite
  FK.** They resolve correctly via the lower-cased surrogate. Severity-flip follow-up
  is no longer strictly gated on the multi-VM extension landing — multi-bridge
  backfill is unblocked sooner than the original prescope sequencing framed.
- **Severity flip timing.** Clean PROD composite-FK orphan count (0 + 0) means the
  flip can happen as soon as a soak window confirms steady state. No hard dependency
  on Phase 4 multi-VM extension completion.
- **Surrogate-key derivation hazard envelope.** The 2 new composite-FK columns share
  the same envelope as the dim's `artemis_protocol_contract_id`. Documented in the
  per-dim guidance addendum: any change to the surrogate derivation must be applied
  byte-for-byte across BOTH the dim's `bronze_protocol_contracts.sql` AND the
  crosswalk's `bronze_protocol_contracts_token_relationships.sql`.
- **Cost / perf.** EXPLAIN plan for the 2 new `relationships` tests against the
  68-row crosswalk + dim shows `LeftOuterJoin + Aggregate` (not `NestedLoop`). The
  crosswalk is small enough that tests are effectively free; this is a pre-emptive
  check rather than a regression risk.
