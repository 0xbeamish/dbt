# Phase 1 — Junction crosswalk schema landed

**Ratified:** 2026-05-19
**Status:** Implemented (MERGED)
**PR(s):** #4796
**Related:** [pegkeeper umbrella rename](2026-05-19-pegkeeper-umbrella-rename.md), [Phase 2 export + operator step](2026-05-19-phase2-export-and-operator-step.md), [Phase 3 Option B two-filter anti-join](2026-05-19-phase3-option-b-two-filter-antijoin.md)

## Decision

Phase 1 of the `protocol_contracts` unified design ships the **junction crosswalk dim**
`gold_protocol_contracts_token_relationships` as an **additive** layer alongside the existing
`gold_protocol_contracts` dim. The legacy single-value `parent_contract_address` column on
the parent dim STAYS in place during the dual-write transition (sunset deferred to Phase 5).

What lands at Phase 1:

- Full medallion subtree (`raw / bronze / silver / gold`) for
  `protocol_contracts_token_relationships`, mirroring the existing `protocol_contracts`
  SCD2 stack shape.
- Bronze applies `LOWER()` to both `contract_address` and `linked_token_address` with
  `vm_type` gating (preserves case for SVM / XRPL / TVM / STELLAR / TON).
- Seed file with 3 smoke-test starter rows exercising distinct `relationship_type` values:
  - `token_issuer_held` (Circle Reserve → USDC)
  - `token_bridge_lock` (Polygon Matic Bridge → USDT)
  - `token_collateral_circulating` (Sky DssLitePsm → USDC — load-bearing third-party-collateral case)
- Analyst-facing enriched view `vw_protocol_contracts_token_relationships_enriched`
  denormalizes the crosswalk against `gold_protocol_contracts` on both endpoints.
- Composite NK on `(chain, contract_address, linked_chain, linked_token_address, relationship_type, active_from)`
  with `active_from NOT NULL` belt-and-suspenders (both seed `not_null` test AND bronze WHERE filter).
- Surrogate key uses `dbt_utils.generate_surrogate_key()` content-hash form over the
  6-column natural key — avoids the surrogate-key derivation hazard documented in
  `models/dimensions/CLAUDE.md`.
- FK tests on `contract_address` and `linked_token_address` back to `gold_protocol_contracts`
  (filtered to `is_current = true` via `dbt_utils.relationships_where`), plus FK tests on
  chain IDs back to `gold_chains_metadata`.
- Per-dim guidance at `models/dimensions/protocol_contracts/CLAUDE.md` covering vocabulary
  (§10.A), directionality (§10.B), governance (§10.C), and design thinking (§10.D).

**Vocabulary lock (v1 enum), 4 values:**

| `relationship_type` | Semantic |
|---|---|
| `token_issuer_held` | Issuer-controlled custody inventory (Circle Reserve, Tether treasury, mint authority). Excluded under `_scrubbed`. |
| `token_bridge_lock` | Bridge contract holds locked inventory backing wrapped/bridged supply on a destination chain. Excluded under `_scrubbed`. |
| `token_wrap_mint` | Wrap-mint authority on the destination chain (factory account / mint program controlling the wrapped representation). Excluded under `_scrubbed`. |
| `token_collateral_circulating` | Third-party collateral that is analytically circulating (USDC at MakerDAO PSM, etc.). NOT excluded under `_scrubbed`. |

The first three are exclusion-relevant under `_scrubbed`; the fourth is analytics-only.

**No SCD2 windowing on the crosswalk** per design §2.A.ii lock — `active_from` / `active_to`
carry the relationship's lifecycle boundary; the parent dim's `is_current` carries the
dim SCD2 boundary.

## Rationale

Legacy `gold_protocol_contracts.parent_contract_address` is a single-value column. That
shape cannot express the relationships that drive correct `_scrubbed` semantics:

1. **Multi-token bridges.** Polygon Matic Bridge, Wormhole, Optimism Standard L1 Bridge,
   and Arbitrum L1 Gateway Router each lock multiple stablecoins (USDC + USDT + DAI). A
   single-parent column can carry one linked token; the other locked balances either
   leaked into circulating supply or required ad-hoc per-chain CASE-WHEN special-casing.
2. **Third-party collateral.** USDC held at the MakerDAO PSM is analytically circulating
   (Maker is not USDC's issuer), but the legacy `contract_type='pegkeeper'` filter wrongly
   excluded it via the same blanket-exclusion treatment as Circle's own reserves.
3. **Symmetric cross-chain semantics.** Wrap-mint authorities on destination chains hold
   the same role as the source-chain bridge locks — both should be excluded under
   `_scrubbed` for the wrapped variant. Single-parent could not express both sides.

A junction-table crosswalk fixes all three at the schema layer (rather than via consumer-side
SQL workarounds). Adding it before Phase 3 derivation rewrite lets reviewers verify the
schema independently of the consumer-side flag changes.

## Alternatives considered

- **In-place `parent_contract_address` widening** (multi-value via LISTAGG or JSON). Rejected:
  loses FK enforceability + makes JOIN-shape SQL harder to read. The junction-table shape is
  the standard data-modelling answer for many-to-many.
- **Anchor relationships on `protocol_code` instead of `(chain, contract_address)`**.
  Rejected: per-deployment overrides become impossible (e.g., MakerDAO PSM on ETH vs Sky
  on ETH — same protocol family, different governance). Address-grain wins.
- **Inline anti-join in `gold_protocol_contracts` view layer** (avoiding a separate dim
  table). Rejected: ties the crosswalk's lifecycle to gold materialization, complicates
  Phase 4 backfill semantics, and prevents the analyst-facing enriched view from
  denormalizing cleanly.

## Implementation

- **Phase 1 (this decision)** — schema + seed + analyst surface + guidance, ADDITIVE.
- **Phase 2** — backfill crosswalk from `parent_contract_address` (hundreds of rows;
  export-script-driven seed expansion). Tracked at [Phase 2 export + operator step](2026-05-19-phase2-export-and-operator-step.md).
- **Phase 3** — rewrite derivation off the crosswalk via per-flavor NOT EXISTS anti-joins.
  Tracked at [Phase 3 Option B two-filter anti-join](2026-05-19-phase3-option-b-two-filter-antijoin.md).
- **Phase 4** — multi-bridge + multi-VM iterative backfill. Tracked at
  [Phase 4 sequencing middleground](2026-05-19-phase4-sequencing-middleground.md),
  [Phase 4 composite FK warn-then-error](2026-05-19-phase4-composite-fk-warn-then-error.md),
  and [Phase 4 NEARVM extension](2026-05-19-phase4-nearvm-extension.md).
- **Phase 5** — sunset `parent_contract_address` column via `__deprecated` rename pattern
  (fail-fast "column not found" behavior).

## Notes / Caveats

- The 3 Phase 1 smoke-test seed rows get OVERWRITTEN by the Phase 2 export-script run
  (`--output` wipes the existing CSV). Sky DssLitePsm → USDC `token_collateral_circulating`
  re-added manually in Phase 2 if needed for `_scrubbed` correctness on Sky's USDC backing
  — see [Sky DssLitePsm row preserved](2026-05-19-sky-dsslitepsm-row-preserved.md).
- The crosswalk is small (~70 rows post-Phase-2, ~2-3k rows ceiling at Phase 4). No
  clustering needed at v1; revisit at 500K rows per Slydell EXPLAIN audit.
- The schema lock on `linked_chain` arrived at Phase 1 even though no cross-chain rows
  have been seeded yet — guarantees Phase 4 cross-VM extension is additive (no schema
  reopen).
