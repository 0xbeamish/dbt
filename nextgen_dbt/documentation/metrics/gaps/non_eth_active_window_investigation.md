# Non-ETH active-window investigation paused

The active-window hypothesis (gokustats-back-end issue #5564) was investigated end-to-end for ETH and resolved as Hypothesis I — the ingest pipeline's active-window filter was the load-bearing cause of the supply gap on certain ETH stablecoins. Non-ETH chains may have analogous gaps; the per-chain investigation is paused per ratified design until those chains are enabled in the rollout sequence.

## Why not yet

ETH is the rollout-anchor chain — Phase 1 + Phase 2 are scoped to ETH-only output via `metrics_enabled_chains()` defaulting to `['ethereum']`. The active-window investigation is scoped per-chain because:

1. **Each chain's ingest pipeline has its own active-window logic.** Different chains use different upstream sources (Goldsky, Flipside, Dune); the active-window filter behavior is source-dependent.
2. **Investigation requires per-chain empirical evidence.** Reproducing the Hypothesis I trace requires Snowflake queries against each chain's bronze/silver tables to confirm the same gap shape exists.
3. **Non-ETH chains aren't yet in the parity ratify sequence.** per ratified design the Phase 1a expansion is paused — chains are added to `metrics_enabled_chains()` one at a time as their parity surfaces ratify.

Paused, not abandoned. Re-opens per chain as that chain enters the rollout.

## Path to resolve

Per-chain investigation pattern (mirrors the ETH Hypothesis I trace):

1. **Identify the chain's bronze/silver address-balance source.** For most EVM chains it's `bronze_<chain>_token_balances` / `silver_<chain>_address_balances` under `nextgen_dbt/models/chains/evm/<chain>/`.
2. **Check for an active-window filter at the silver layer.** The ETH issue was a date-cutoff filter that excluded historical-but-active addresses. Other chains may apply the same shape via per-chain staging models.
3. **Run the gap-shape query**: for the affected stablecoin contract on that chain, compare per-address `balance_native > 0` counts in bronze vs silver. A material difference indicates an active-window filter is dropping rows.
4. **File a gokustats-back-end issue** if reproduced — same pattern as #5564 but per-chain. Cross-link from this gap entry.
5. **Update [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md)** with the verified asymmetry.

## Sequencing

Re-opens per-chain in this order (matching the parity ratification sequence):
- ETH (resolved as Hypothesis I — gokustats #5564).
- Next: per Phase 1a expansion sequence once it resumes. Polygon, Base, Arbitrum likely first.
- Non-EVM chains (Solana, Tron, TON, etc.): after the EVM expansion completes.

## Tracking

- ETH (resolved): `Artemis-xyz/gokustats-back-end#5564` (closed; Hypothesis I confirmed).
- Non-ETH: tracking-only as of 2026-05-14 — no per-chain issues filed because per-chain investigation is paused. Will be filed as each chain enters the rollout.

## Cross-refs

- Lens 1 archaeology: [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md)
- Resolved (ETH): `gokustats-back-end#5564` — Hypothesis I confirmed; active-window filter at silver layer.
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §Phase 1a (expansion sequence).
- Related synthesis: [`../synthesis/next_steps.md`](../synthesis/next_steps.md)
