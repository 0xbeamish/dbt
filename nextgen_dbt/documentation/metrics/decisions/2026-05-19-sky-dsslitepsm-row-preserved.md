# Sky DssLitePsm — Phase 1 smoke-test row preserved as analytical seed

**Ratified:** 2026-05-19
**Status:** Implemented (LANDED with Phase 1)
**PR(s):** #4796 (Phase 1 smoke-test rows), #4801 (Phase 2 caveat note)
**Related:** [Phase 1 junction crosswalk schema](2026-05-19-phase1-junction-crosswalk-schema.md), [Phase 2 export + operator step](2026-05-19-phase2-export-and-operator-step.md), [pegkeeper umbrella rename](2026-05-19-pegkeeper-umbrella-rename.md)

## Decision

The Sky DssLitePsm → USDC `token_collateral_circulating` row from Phase 1's smoke-test
seed is **preserved as the canonical example** of the third-party-collateral relationship
in the unified design. The row pattern:

- `chain = ethereum`
- `contract_address` = Sky DssLitePsm (the contract holding USDC backing for DAI)
- `linked_chain = ethereum`
- `linked_token_address` = USDC contract
- `relationship_type = token_collateral_circulating`

Sky's role: successor protocol to MakerDAO; holds USDC as third-party collateral
backing DAI issuance, not as Sky's own issuance. USDC at this address is
**analytically circulating** (Sky is not USDC's issuer) — same structural pattern as
the MakerDAO USDC PSM, in a different protocol family.

The Phase 1 seed also includes Sky as DAI's issuer under `contract_type='peg_stability_mechanism'`
with `contract_subtype='sky_lite_psm'` in `protocol_contracts_seed.csv` (from #4796's
16-row migration under the new umbrella).

## Rationale

**Sky DssLitePsm is the §2.C load-bearing case for the unified design.** It demonstrates
all three of:

1. **Third-party collateral semantics** — USDC at this address is held by Sky (not
   issued by Sky); the analytical treatment should preserve USDC's circulating supply.
2. **The crosswalk's necessity** — under legacy single-parent `parent_contract_address`,
   Sky DssLitePsm could only carry one `token_issuer_held`-equivalent relationship (DAI
   as Sky's own issuance). The USDC third-party relationship was inexpressible without
   the junction table.
3. **The `token_collateral_circulating` vocabulary** — the 4th `relationship_type` v1
   value exists specifically for this pattern. Removing the example row from the seed
   would orphan the vocabulary entry.

**Preserving the smoke-test row is non-trivial** because the Phase 2 export script
(`export_protocol_contracts_token_relationships_seed.py`) wipes the existing CSV on
`--output`. Auto-migration emits Sky DssLitePsm → DAI `token_issuer_held` (the
structural relationship Sky has as DAI's issuer) but does NOT emit the
USDC `token_collateral_circulating` row, because the legacy
`parent_contract_address` column on the dim only holds DAI.

## Alternatives considered

- **Let the Phase 2 export script overwrite and drop the smoke-test row.** Rejected —
  loses the canonical example of `token_collateral_circulating` from the seed, breaks
  the analytical pattern symmetry with the MakerDAO USDC PSM crosswalk row, and removes
  a load-bearing test case for Phase 3 verification.
- **Move Sky DssLitePsm → USDC to a separate analytical-only seed file.** Rejected —
  creates a two-source-of-truth problem for crosswalk content. The seed is the
  single source of truth for the dim's contents; analytical examples that exemplify
  the schema's semantics belong in the same place as the schema's operational rows.
- **Encode Sky DssLitePsm → USDC `token_collateral_circulating` as a hard-coded
  exception in the export script.** Rejected — the export script should be data-driven
  off `gold_protocol_contracts` content, not carry per-row business logic. Hard-coded
  exceptions there would multiply as Phase 4 multi-bridge backfill adds more cases.

## Implementation

- **Phase 1** (#4796) — 3 smoke-test rows in the initial seed including Sky DssLitePsm →
  USDC `token_collateral_circulating`.
- **Phase 2** (#4801) — caveat note in the PR body acknowledging the script's
  CSV overwrite, with the manual-readd path documented as a 1-row follow-up if
  `_scrubbed` correctness on Sky's USDC backing requires it.
- **Phase 4 multi-bridge backfill** — natural fold-in moment to re-add the Sky
  DssLitePsm → USDC row alongside the multi-bridge starter rows, if not addressed by
  a Phase 3 verification follow-up first.

## Notes / Caveats

- **Verify the row's presence on each export-script re-run.** Operators running the
  Phase 2 script must check the post-export CSV for the Sky DssLitePsm → USDC row and
  manually append it back if missing. Documented in the Phase 2 operator-step PR body
  caveats.
- **Sky is the successor to MakerDAO** in the Maker→Sky spin-off. Both protocols hold
  USDC as third-party collateral; the unified design's `token_collateral_circulating`
  vocabulary accommodates both without ambiguity. If future protocols emerge with
  similar third-party-collateral patterns (Frax, Liquity USD modules, etc.), they slot
  into the same vocabulary without schema change.
- **DAI-side relationship** — Sky as DAI's issuer is captured at the parent dim level
  via `contract_type='peg_stability_mechanism'` + `contract_subtype='sky_lite_psm'`.
  Whether to ALSO add a Sky DssLitePsm → DAI `token_issuer_held` crosswalk row is
  open; the auto-migration emits it (Phase 2 script's `pegkeeper → token_issuer_held`
  mapping). The crosswalk row is the canonical expression of the relationship;
  `parent_contract_address` on the dim becomes redundant once Phase 5 retires it.
