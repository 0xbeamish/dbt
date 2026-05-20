# Open legacy bug fixes

Three legacy bug fixes were filed during the Lens 1 archaeology sweep (2026-05-13) and remain open per the Fork A=F (fix-on-fold-in — decision-history series resolving "Fork A → Option F"; distinct from the C-series Fork A renamed to `tighten_scrubbed_to_legacy_categories`) decision in `../decisions_log.md`. They are tracking-only on the nextgen side — the fixes apply to the legacy pipeline, but Fork F (the same decision-history Option F, not the C-series `reserve_balance_zeroing` mechanism) means parity targets reflect the *corrected* state once each fix merges.

## Why not yet

The Lens 1 archaeology sweep empirically verified three asymmetries in the legacy per-chain supply-zeroing umbrella (see `../legacy_methodology/asymmetries_verified.md`). Each is a legacy-side correctness bug — chains where the per-chain CASE in `stablecoin_metrics_automatic_labels.sql` was either missing premint coverage entirely or had an asymmetric umbrella that didn't include all reserve-style addresses for the chain.

Per Fork A=F (decision-history series — "Fork A resolves to Option F" — distinct from the C-series Fork A renamed to `tighten_scrubbed_to_legacy_categories` in the taxonomy doc): the fix lives in legacy, not in nextgen. Nextgen's parity cube applies the *intended* umbrella (`reserve_address_exclusion` 4-arm: `treasury`, `bridge`, `peg_stability_mechanism`, `premint`) uniformly across chains — when the legacy fix merges, the legacy↔parity drift on those contracts collapses.

The legacy fixes haven't merged because:
1. Each is a per-chain change to the macro's chain-asymmetric CASE — touches a load-bearing legacy file. Requires care.
2. Phase 1 + Phase 2 scope was strictly nextgen-side. The legacy fixes are tracked outside the rollout playbook.
3. Sequencing with the parity comparison signal — fixing legacy without parity in place would surface the gap loudly but with nowhere to land the comparison.

## Path to resolve

Each fix is independent:

- **#4567 — arbitrum**: legacy supply-zeroing umbrella for arbitrum is missing premint coverage. The macro's chain-asymmetric CASE (`stablecoin_metrics_automatic_labels.sql:12-39`) needs a new branch for arbitrum that mirrors the polygon/avalanche pattern (`'solana', 'celo', 'ton', 'sui', 'polygon', 'avalanche', 'aptos', 'kaia', 'katana', 'near'` — extend to include `'arbitrum'`).

- **#4568 — avalanche + polygon**: both chains have premint coverage but the umbrella is narrower than expected. Empirically verified bridges that should zero are not zeroing. Fix is per-chain seed/dim updates in the relevant `fact_<chain>_stablecoin_premint_addresses` / `fact_<chain>_stablecoin_bridge_addresses` tables.

- **#4569 — sei**: legacy has no premint coverage at all for sei. Adding sei to the `'solana', 'celo', 'ton', 'sui', 'polygon', 'avalanche', 'aptos', 'kaia', 'katana', 'near'` branch is the shape; backfill of `fact_sei_stablecoin_premint_addresses` is the prerequisite.

Each fix's PR body should cite the asymmetries-verified evidence file path + the seed/dim row count that's expected to flip.

## Tracking

- `Artemis-xyz/dbt#4567` — arbitrum premint coverage. Open.
- `Artemis-xyz/dbt#4568` — avalanche + polygon umbrella widening. Open.
- `Artemis-xyz/dbt#4569` — sei premint coverage. Open.

Status checked 2026-05-14 — no PRs in flight on any of the three.

## Cross-refs

- Decisions: [`../decisions_log.md`](../decisions_log.md) Fork A=F (fix-on-fold-in).
- Empirical evidence: [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md)
- Supply methodology: [`../legacy_methodology/supply_zeroing.md`](../legacy_methodology/supply_zeroing.md)
- Affected metric: [`../definitions/supply.md`](../definitions/supply.md) (parity-vs-legacy alignment depends on legacy fixes landing).
- Legacy macro: `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39`.
