# No nextgen p2p production cube

There is no production cube in `nextgen_dbt/models/metrics/cubes/` that surfaces a p2p-filtered stablecoin transfer slice. Legacy emits `stablecoin_transfer_volume_p2p` via per-chain `fact_<chain>_p2p_stablecoin_transfers` upstream-filtered fact tables; nextgen currently has no equivalent production surface.

## Why not yet

Phase 1 sequenced the *transfer_volume_all* family first (`agg_daily_evm_token_transfer_metrics` + chain/contract-grain siblings + parity cubes). The p2p semantic requires:

1. A dim or flag that classifies addresses as smart-contract-vs-EOA on the nextgen side. The labeled view already carries `is_wallet` (via EOA address dim) — adequate as the load-bearing flag.
2. A decision on whether to materialize the p2p slice as a dedicated cube vs surface it as additional columns on the existing transfer metrics cubes.

Phase 2 then prioritized Fork F (parity methodology layer for supply) and the comparison-cube thinning (PR #4559). Bandwidth pacing pushed p2p production-cube to Phase 3.

Per Chris tg 3740 the gap is explicitly named on the Phase 3 candidate list.

## Path to resolve

**Deliverable shape** (proposed; ratify before implementation):

- New cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics_p2p.sql`
  - Grain: (block_date, artemis_chain_id, chain, contract_address, token_symbol, token_asset_class)
  - Filter: `is_from_address_circulating AND is_to_address_circulating AND is_wallet_from AND is_wallet_to`
    (Fork F + EOA-both-sides; matches legacy's `fact_<chain>_p2p_stablecoin_transfers` upstream filter).
  - Columns: `transfer_volume_usd`, `transfer_volume_native`, `transfer_count`, `unique_senders`, `unique_receivers`.

- New parity sibling: `nextgen_dbt/models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics_p2p.sql`
  - Uses `legacy_p2p_filter` macro (already exists at `nextgen_dbt/macros/comparison/legacy_p2p_filter.sql`) — applies the strict-p2p filter chain (self-transfer + intra-CEX/MM exclusion + NULL/zero amount filter).
  - Output column shape mirrors the production cube; parity-comparison-ready.

- Chain-grain sibling: `agg_daily_evm_token_transfer_metrics_chain_p2p.sql` (and parity sibling) — see [`chain_grain_p2p_artemis_rollups.md`](chain_grain_p2p_artemis_rollups.md).

- Comparison view: extend `vw_comparison_stablecoin_transfer_volume_p2p.sql` to thin its nextgen + parity arms into SELECT-from-cube once the cubes exist (mirror the Phase 2 thinning pattern in `vw_comparison_stablecoin_supply.sql`).

**Sequencing**:

1. Phase 2 closeout — current parity cube family ratified.
2. Phase 3 planning doc lands (TBD).
3. Cube + parity sibling + chain-grain rollups land in a single PR (mirroring the Phase 2.2 supply-cube pattern from PR #4559).
4. Comparison-view thinning lands in a follow-up.

## Tracking

Tracking-only as of 2026-05-14 — no GitHub issue filed. Will be tracked in the Phase 3 planning doc when scoped.

## Cross-refs

- Definition: [`../definitions/transfer_volume_p2p.md`](../definitions/transfer_volume_p2p.md)
- Existing macro: `nextgen_dbt/macros/comparison/legacy_p2p_filter.sql`
- Existing comparison view: `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_p2p.sql`
- Related gap: [`chain_grain_p2p_artemis_rollups.md`](chain_grain_p2p_artemis_rollups.md)
- Phase 2 reference pattern: `nextgen_dbt/models/metrics/evm/parity/parity_agg_daily_evm_token_supply.sql` (cube-internal architecture).
