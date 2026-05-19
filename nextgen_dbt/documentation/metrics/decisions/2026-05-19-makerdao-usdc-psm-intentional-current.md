# MakerDAO USDC PSM — intentional `is_current=TRUE`, NULL `parent_contract_address`

**Ratified:** 2026-05-19
**Status:** Implemented (MERGED)
**PR(s):** #4801 (seed re-add + design doc §2.C clarification)
**Related:** [pegkeeper umbrella rename](2026-05-19-pegkeeper-umbrella-rename.md), [Phase 2 export + operator step](2026-05-19-phase2-export-and-operator-step.md), [Phase 3 Option B two-filter anti-join](2026-05-19-phase3-option-b-two-filter-antijoin.md)

## Decision

The MakerDAO USDC PSM contract `0x37305b1cd40574e4c5ce33f8e8306be057fd7341` is
**re-added** to `protocol_contracts_seed.csv` after #4792's retire, under the new
`peg_stability_mechanism` umbrella:

- `protocol_code = makerdao`
- `contract_type = peg_stability_mechanism`
- `contract_subtype = maker_usdc_psm` (mirrors the `sky_lite_psm` / `curve_pegkeeper`
  subtype-naming convention)
- `parent_contract_address = NULL` (intentional)
- `is_current = TRUE` (intentional; previously misread as "stale row, fix-forward via
  Phase 3")

USDC held at this address is `token_collateral_circulating` — a third-party-collateral
relationship modeled via the crosswalk at Phase 2 (#4801). DAI is MakerDAO's own
issuance, not a third-party-held relationship, so no DAI-side crosswalk row is needed.

## Rationale

**The row went missing in #4792's retire.** That PR removed MakerDAO USDC PSM under the
"retire pegkeeper category" framing, parking it under `contract_type='premint'` in some
attempts and removing it entirely in others. Post-#4796's `peg_stability_mechanism`
umbrella rename, the row has a proper home — re-adding it prevents delete-by-absence on
the next gold rebuild.

**`is_current=TRUE` is intentional, not stale.** The MakerDAO USDC PSM contract is live
on-chain and analytically relevant. The earlier "stale row, fix-forward via Phase 3"
framing was a misread of the dim's state — the gold row stayed `is_current=TRUE` after
#4792 because the SCD2 close event never fired (the row was deleted from the seed, not
retired by a versioned update). The fix is to re-add the row, not to fix-forward via
derivation-side workarounds.

**`parent_contract_address=NULL` is intentional, not missing data.** The per-pair
semantic for USDC at this address is `token_collateral_circulating` (USDC is
third-party collateral, not Maker-issued). That relationship lives on the crosswalk,
not on the legacy single-parent column. Leaving the parent NULL prevents future
auto-migration runs of the Phase 2 export script from emitting an incorrect
`token_issuer_held` row for this address.

**`contract_subtype=maker_usdc_psm` (not `maker_psm`).** Naming-convention discipline:
the subtype encodes BOTH the vendor (`maker`) AND the specific PSM instance (`usdc`).
A bare `maker_psm` would conflate this contract with a hypothetical future DAI-PSM or
other vendor variants. The longer name is a one-time cost paid in the seed file; the
read-side win is clear vendor + asset disambiguation.

## Alternatives considered

- **Leave the row deleted and fix-forward via Phase 3 derivation.** Rejected — the
  Phase 3 derivation operates on dim rows present in `gold_protocol_contracts`. With
  the row absent, the derivation would never see the contract to crosswalk-anti-join
  against it, and the contract's holdings would silently flow into `_raw` without ever
  being considered for `_scrubbed` exclusion either way.
- **Re-add with `parent_contract_address='0xa0b8…'` (USDC).** Rejected — the legacy
  `parent_contract_address` column carries a single-value `token_issuer_held` semantic
  by convention. Filling it with USDC would assert "Maker is USDC's issuer" — semantically
  wrong. Crosswalk's `token_collateral_circulating` row carries the correct semantic.
- **Re-add under `contract_type='treasury'`.** Rejected — Maker PSM is an algorithmic
  supply-management contract, not a passive reserve. The new `peg_stability_mechanism`
  umbrella is the structurally correct home.

## Implementation

- **`protocol_contracts_seed.csv`** — 1 row re-added under the new umbrella (#4801).
- **`protocol_contracts_token_relationships_seed.csv`** — 1 manually-authored
  `token_collateral_circulating` row added at Phase 2 (#4801). Auto-migrated
  `token_issuer_held` row from the export script was REMOVED in the same PR.
- **Design doc §2.C** — one-line status note added clarifying that the row stays
  `is_current=TRUE` intentionally; re-added to the seed under
  `peg_stability_mechanism + maker_usdc_psm`; per-pair USDC semantic on the crosswalk
  is `token_collateral_circulating`.

## Notes / Caveats

- **Phase 3 verification expects MakerDAO USDC PSM as a `now_included` divergence.**
  Joanna's 10-stablecoin × 30-day diff query identifies this address as flipping from
  excluded (legacy `contract_type='pegkeeper'` blanket-exclusion) to circulating
  (crosswalk's `token_collateral_circulating` not in the `_scrubbed` exclusion set).
  ~4.02B USDC reclassified — by design. This is one of two expected-divergence
  categories at Phase 3 (the other being multi-bridge `now_excluded`).
- **SCD2 delete-by-absence bug** (pre-#4801): bronze accumulates + silver incremental
  filter on `observed_at` means missing-from-seed rows produce NO SCD2 close event.
  The MakerDAO USDC PSM gold row stayed `is_current=TRUE` after #4792 because of this
  semantic. Re-adding the row in #4801 keeps the dim's state internally consistent
  going forward; the prior "fix-forward via Phase 3" framing is superseded.
- **Phase 2 export-script idempotency** — with the re-added row's
  `parent_contract_address=NULL`, future export-script re-runs will NOT emit a
  duplicate-conflicting `token_issuer_held` row for this address. The manual
  `token_collateral_circulating` row in the crosswalk seed is stable across re-runs.
