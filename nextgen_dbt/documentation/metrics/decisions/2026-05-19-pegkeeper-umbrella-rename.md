# `pegkeeper` → `peg_stability_mechanism` umbrella rename

**Ratified:** 2026-05-19
**Status:** Implemented (MERGED)
**PR(s):** #4796 (atomic landing with Phase 1 junction crosswalk)
**Related:** [Phase 1 junction crosswalk schema](2026-05-19-phase1-junction-crosswalk-schema.md), [MakerDAO USDC PSM intentional-current](2026-05-19-makerdao-usdc-psm-intentional-current.md)

## Decision

Collapse `pegkeeper` and `psm` (peg-stability-module) into a single
`contract_type='peg_stability_mechanism'` Level-1 umbrella. Vendor-specific implementations
move down a level into `contract_subtype`:

- `maker_psm` — MakerDAO Peg Stability Module
- `sky_lite_psm` — Sky DssLitePsm (Sky / Maker successor)
- `curve_pegkeeper` — Curve crvUSD PegKeeper / Controller pairs
- `frax_amo` — Frax Algorithmic Market Operations
- `maker_usdc_psm` — MakerDAO USDC PSM (added in Phase 2 follow-up, #4801)

Reverses #4792's "retire `pegkeeper` category" decision. The 16 rows that #4792 had parked
under `contract_type='premint'` lift back to a proper home under the new umbrella:

- 15 Curve crvUSD pegkeeper/controller rows → `contract_type='peg_stability_mechanism'`,
  `contract_subtype='curve_pegkeeper'`.
- 1 Sky DssLitePsm row → `contract_type='peg_stability_mechanism'`,
  `contract_subtype='sky_lite_psm'`.

`accepted_values` test on `contract_type` updated: `'pegkeeper'` removed, `'peg_stability_mechanism'`
added. Test is scoped to `is_current=TRUE` — historical SCD2 versions preserve their
pre-rename `contract_type` labels for audit-trail fidelity per `models/dimensions/CLAUDE.md`
retire-flag semantics.

Cross-repo sweep accompanies the schema rename:

- **SQL conditional IN-clauses** rewritten across `vw_evm_address_balances_enriched`
  (1 site), `vw_evm_token_transfers_enriched` (4 sites + 1 comment), `raw_address_labels`
  (1 site).
- **13 `documentation/metrics/*.md` files** renamed: decisions_log, definitions/{supply,
  tokenholder_count, daily_txns}, flavors/scrubbed, gaps/legacy_bug_fixes_open,
  implementation_path/source_data_ingestion, nextgen_architecture/{schema,
  treasury_premint_semantic_alignment}, pipeline_arms, rollout_playbook,
  dim_tables_by_chain/ethereum, legacy_nextgen_mapping.

**Intentionally preserved as `pegkeeper`:**

- Product names — `crvUSD pegKeeper`, `Curve crvUSD PegKeepers` (proper nouns).
- The `curve_pegkeeper` `contract_subtype` value — new vendor label reusing the
  historical term for a specific implementation family.
- `source_identifier` provenance tags — `ethereum_pegkeeper_0x9201da0d` etc. (immutable
  audit-trail tags).
- Python regex patterns matching legacy comment text in upstream ingestion.

## Rationale

Two separate top-level categories (`pegkeeper` AND `psm`) for the same semantic concept
violated the "one metric, defined once" principle at the `contract_type` enum layer:

1. **PSM and pegkeeper are the same mechanism class.** Both are smart contracts that
   maintain a stablecoin's peg via algorithmic supply management — minting when the price
   exceeds the peg, redeeming when it falls below. The implementation differs (PSM uses
   1:1 collateral swap; pegkeeper uses bonding-curve issuance), but the analytical
   treatment is identical for `_scrubbed` purposes: the contract's holdings are
   protocol-internal, not user-circulating.
2. **First-class umbrella status earned.** Algorithmic supply management is semantically
   distinct from passive reserve / bridge holding. Folding into `treasury` would have
   lost the analytical signal that "this address actively manipulates supply" — a useful
   distinction for protocol-level analysis even where it doesn't change `_scrubbed`
   inclusion.
3. **Subtype carries the vendor variation.** `contract_subtype` is the right grain for
   vendor-specific behavior — same place where `wormhole` / `layerzero_oft` / `circle_cctp`
   already live under the `bridge` umbrella, and where `reserve` / `primary_reserve` /
   `minter` / `protocol_owned_liquidity` live under the `treasury` umbrella.

This collapses #4792's tactical "retire `pegkeeper`" to a structural fix: the right answer
was never to retire the category — it was to elevate `psm` from a second top-level type
into the same umbrella, and route both through a unified naming.

## Alternatives considered

- **Keep both `pegkeeper` and `psm` as separate top-level types.** Rejected — analytical
  treatment is identical; the vendor variation is the only thing that differs, and that
  belongs at `contract_subtype`, not `contract_type`.
- **Fold into `treasury`.** Rejected — loses the algorithmic-supply-management signal.
  Reserve holders (passive) and supply manipulators (active) are different analytical
  classes even when their `_scrubbed` treatment converges.
- **Retire entirely** (the #4792 path). Rejected — created the orphan-16-rows problem
  this rename fixes, and required downstream consumers to special-case under the
  legacy `premint` umbrella which never carried correct semantics for these contracts.

## Implementation

- **Schema** — `accepted_values` test on `contract_type` updated to swap `'pegkeeper'` for
  `'peg_stability_mechanism'`; test scoped `is_current=TRUE`.
- **Seed** — 16 rows migrated to the new umbrella with appropriate `contract_subtype`.
- **README + Level-2 subtype section** — new "Peg-Stability-Mechanism Subtypes" section
  documenting the 4 subtypes.
- **Consumer-side sweep** — 6 SQL files + 13 documentation files updated atomically.
- **Backward-compat** — `'premint'` retained in the `contract_type` enum as a legacy
  marker; inline schema comment notes it as deprecated. New entries use `'treasury'` +
  appropriate `contract_subtype`. Historical SCD2 rows preserve original labels.

## Notes / Caveats

- The atomic landing (rename + 16-row migration + cross-repo sweep) in a single PR was
  ratified explicitly ("Option B + sunset #4794") rather than splitting into multiple PRs.
  Single-PR-with-sweep avoided the inconsistency window where docs and SQL would
  temporarily reference different vocabulary.
- Future renames that touch a contracted-or-near-contracted enum should follow this
  shape: schema rename + seed migration + consumer-side IN-clause sweep + docs sweep
  in one atomic landing.
- The `curve_pegkeeper` `contract_subtype` value preserves the historical term as a
  vendor label — this is intentional, not a sweep oversight. Curve's contracts are
  literally branded "PegKeeper."
