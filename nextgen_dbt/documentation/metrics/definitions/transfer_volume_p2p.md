# `stablecoin_transfer_volume_p2p`

Peer-to-peer stablecoin transfer volume — gross "all" volume minus contract-mediated transfers (transfers where either side is a smart contract address, including CEX deposit/withdraw flows, DEX pool legs, multisigs). Legacy reads a *different upstream fact table* than the "all" branch.

## Legacy

Source: [`macros/stablecoins/stablecoin_metrics_p2p.sql:1-67`](../../../macros/stablecoins/stablecoin_metrics_p2p.sql) — per-chain macro invoked by `fact_<chain>_stablecoin_metrics_p2p`.

**Critical difference from `_all`**: this macro reads `fact_<chain>_p2p_stablecoin_transfers` — a *pre-filtered* fact table — not the same `fact_<chain>_stablecoin_transfers` that backs the "all" branch. The p2p filter has already been applied upstream by the per-chain p2p staging models:

```sql
-- macros/stablecoins/stablecoin_metrics_p2p.sql:13-18
, token_address as contract_address
, symbol
, amount_usd as transfer_volume
, to_address
from {{ ref("fact_" ~ chain ~ "_p2p_stablecoin_transfers") }} t
left join {{ ref( "fact_" ~ chain ~ "_stablecoin_contracts") }} c
```

Aggregation pattern is otherwise identical to `_all` — `SUM(transfer_volume)` per (date, from_address, contract) with `amount_usd > 0`.

## Nextgen

**No production p2p cube exists today.** The `vw_evm_token_transfers_labeled` view carries a `labeled_transfer_type` column derived from `is_from_address_circulating` + `is_to_address_circulating` + EOA labels, so a downstream cube *could* surface a p2p-filtered slice — but no production cube does so currently. The transfer-side cubes (`agg_daily_evm_token_transfer_metrics`, `agg_daily_evm_token_metrics_chain`) carry the gross "all" totals plus mint/burn/release/deposit slices, not a p2p slice.

The comparison view `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_p2p.sql` exists for the legacy↔nextgen comparison signal, but its parity arm computes the p2p semantic *inline* (via the `legacy_p2p_filter` macro) rather than reading from a parity cube.

## Drift expectation

- **Production vs legacy (lg ↔ nx)**: not currently emitted by a cube — comparison surfaced from the inline parity arm in the comparison view, which mirrors legacy methodology over the nextgen substrate.
- **Parity vs legacy (lg ↔ parity)**: cent-perfect on the strict-p2p filter chain (self-transfer + intra-CEX/MM exclusion + NULL/zero amount filter) per #4516. Empirically validated on USDC/USDT ethereum.

## Status

**TBD — gap.** See [`../gaps/nextgen_p2p_cube.md`](../gaps/nextgen_p2p_cube.md).

A production `agg_daily_evm_token_transfer_metrics_p2p` cube + parity sibling `parity_agg_daily_evm_token_transfer_metrics_p2p` would close the loop. Phase 3 candidate per Chris tg 3740 gap-list.

## Cross-refs

- Filter macro: `nextgen_dbt/macros/comparison/legacy_p2p_filter.sql` (strict-p2p sibling of `legacy_all_filter`).
- Comparison view: `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_p2p.sql`
- Gap entry: [`../gaps/nextgen_p2p_cube.md`](../gaps/nextgen_p2p_cube.md)
- Chain-grain p2p gap: [`../gaps/chain_grain_p2p_artemis_rollups.md`](../gaps/chain_grain_p2p_artemis_rollups.md)
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F.
