# `_scrubbed` uniformity vs legacy per-chain asymmetry — deliberate divergence

**Ratified:** 2026-05-19
**Status:** Implemented (LIVE in prod via Phase 3 #4804)
**PR(s):** referenced via #4804 (Phase 3 anti-join), #4796 (Phase 1 schema lock), Fork A original ratify (2026-05-14)
**Related:** [Phase 1 junction crosswalk schema](2026-05-19-phase1-junction-crosswalk-schema.md), [Phase 3 Option B two-filter anti-join](2026-05-19-phase3-option-b-two-filter-antijoin.md)

## Decision

The nextgen `_scrubbed` flavor applies its filter set **uniformly across all chains**,
including chains where the legacy per-chain `_all` arm has documented asymmetries (sei /
avalanche / polygon / arbitrum). This is a **deliberate divergence** from legacy: the
parity surface is MORE correct than legacy on those 4 axes, and that is the intended
state.

Originally ratified as Fork A=F (Fix-on-Fold-in via nextgen assets) on 2026-05-14:
parity / production cubes read `gold_protocol_contracts` (nextgen-native, no runtime
legacy join) and apply legacy methodology via a CASE-WHEN supply-zeroing layer +
transfer mint/burn tagging. The 4 known legacy asymmetries become fix-on-fold-in
opportunities — corrected during the migration step rather than mirrored bit-for-bit.

Re-affirmed on 2026-05-19 at Phase 3 (#4804) landing time when the crosswalk-based
anti-join derivation amplified the per-chain coverage gain (crosswalk's multi-token
shape catches multi-bridge cases that the legacy single-parent column on
`fact_<chain>_stablecoin_premint_addresses` / `_bridge_addresses` could not express).

## Rationale

**Why deliberate divergence from legacy is the right answer here:**

1. **Legacy per-chain asymmetry is a bug, not a feature.** The legacy `_all` arm uses
   per-chain `fact_<chain>_stablecoin_premint_addresses` and `_bridge_addresses` dims
   that were curated chain-by-chain over years with inconsistent coverage. Known
   asymmetries (sei #4569, avalanche #4568, polygon #4568, arbitrum #4567) reflect
   accumulated coverage gaps — they are not analytically intentional.

2. **Crosswalk-based derivation is uniform by construction.** The Phase 3 anti-join
   derivation reads ONE source (`gold_protocol_contracts_token_relationships`) for
   ALL chains. The same `relationship_type` exclusion set applies uniformly. A new
   `token_bridge_lock` row added for any chain takes effect immediately in
   `_scrubbed` for that chain without per-chain SQL adjustments.

3. **Parity surface ends up MORE correct than legacy on the 4 axes.** Arbitrum's
   $3.75B fake-supply asymmetry (dbt#4567) — caused by missing premint-address
   coverage in the legacy per-chain dim — is corrected when the unified crosswalk
   captures the missing rows. The QH `LEGACY_VALUE` arm still shows the legacy bug;
   the `nextgen_scrubbed_value` arm shows the corrected value. Reviewer-facing
   divergence is expected and analytically justified.

4. **Legacy bugs stay open as tracking issues — no legacy-side fix in Phase 2/3.**
   Per Fork A=F ratify: the 3 legacy bugs (dbt#4567 arbitrum / #4568
   avalanche+polygon / #4569 sei) stay open as tracking issues. The parity surface is
   corrected; legacy remains buggy on those axes by design. Closing them would imply
   a legacy-side fix that is explicitly out of scope.

**Why this is `_scrubbed` (not `_raw`):**

`_scrubbed` is the "legacy `_all` arm mirror" by intent — but the mirror is
**semantic mirror**, not bit-for-bit reproduction. The semantic is:

- `_scrubbed` excludes the same CLASS of addresses that legacy `_all` excludes
  (treasuries, bridges, peg-stability mechanisms, wrap-mint authorities).
- `_scrubbed` uses BETTER COVERAGE of that class than legacy had (uniform across
  chains; multi-token-bridge correct).

`_raw` carries no exclusion of any address class. The legacy `_all` arm is closer to
`_scrubbed` than to `_raw` — even where legacy's coverage was incomplete on a per-chain
basis. The Phase 3 verification framework (Joanna's 10-stablecoin × 30-day diff)
encodes this as **strict zero unexpected divergence** with the per-chain asymmetry
captured as expected divergence in the §4 categories.

## Alternatives considered

- **Mirror legacy bit-for-bit (per-chain asymmetry preserved in `_scrubbed`).**
  Rejected — would import the legacy bugs into nextgen, defeating the entire
  point of the unified crosswalk. The Fork A=M option (Mirror Verbatim with
  runtime legacy join) was ratified-out on 2026-05-14.
- **Add a `_scrubbed_legacy_parity` column carrying the bit-for-bit legacy
  reproduction.** Rejected — three-column proliferation; downstream consumer cost
  outweighs the analytical value. Reviewers needing the legacy value already have
  the QH `LEGACY_VALUE` arm.
- **Fix the legacy per-chain dims in parallel with Phase 2/3.** Rejected — would
  expand scope beyond the unified design; legacy is in sunset trajectory and
  per-chain dim fixes there are not the lever to push. Fix at the nextgen level
  (uniform crosswalk) and leave legacy where it is.

## Implementation

The deliberate divergence is implemented across multiple Phase landings:

- **Phase 1 (#4796)** — schema lock on uniform 4-value `relationship_type` enum applied
  globally across chains. No per-chain branching at the dim layer.
- **Phase 2 (#4801)** — multi-bridge starter rows (Polygon Matic Bridge multi-token,
  Wormhole, Optimism, Arbitrum L1 Gateway Router) added at the seed layer. These rows
  ARE the per-chain asymmetry correction at the data layer.
- **Phase 3 (#4804)** — anti-join derivation operates on the crosswalk uniformly; no
  per-chain CASE-WHEN. The `_scrubbed` column on every cube derives from one query
  shape applied to all chains.
- **Joanna's Phase 3 verification (post-merge)** — explicit expected-divergence
  framing categorizes the per-chain corrections as "now_excluded" expected
  divergences (Polygon Matic Bridge DAI ~763M correctly excluded under the
  crosswalk's multi-token shape, etc.).

## Notes / Caveats

- **Reviewer signal: divergence on the 4 axes is NOT a regression.** Phase 3
  verification empirically validated this — the 10-stablecoin × 30-day diff showed
  divergences on the expected axes (multi-bridge `now_excluded`, MakerDAO USDC PSM
  `now_included`) and zero unexpected divergences. The pass criterion was strict
  zero unexpected divergence, not "exact legacy reproduction."
- **Future per-chain governance — flag, don't fix in legacy.** When a new per-chain
  coverage gap is discovered (e.g., a new chain's bridge contracts not yet seeded),
  the fix lands in the nextgen seed + crosswalk, not in the legacy per-chain dim.
  Legacy stays in sunset trajectory.
- **`_p2p` + `_artemis` retirement is the bigger semantic divergence.** The
  per-chain asymmetry decision sits inside the larger Chris-ratified retirement of
  the `_p2p` and `_artemis` legacy arms from QH/production consumption (see
  `pipeline_arms.md` + `sunset_decisions_log.md` for that ratify). The per-chain
  uniformity decision is a sub-case of the broader "nextgen ships ONE flavor mirror
  (`_scrubbed`), not three arms" design.
- **Coverage Wallet Wallet.** Phase 4 multi-VM extension brings the same uniform-coverage
  promise to NEARVM (#4813), SVM (Chris-gated), and XRPL (Chris-gated). The per-chain
  asymmetry framing extends across VM boundaries: nextgen `_scrubbed` is uniform across
  VMs by construction, where legacy had no analog at all on non-EVM domains.
