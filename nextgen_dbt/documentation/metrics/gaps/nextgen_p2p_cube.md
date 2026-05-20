# Historical `_p2p` Cube Investigation — Superseded

**Status:** superseded reference. The current ratified route is `_raw` + `_scrubbed`; `_p2p` is **sunset from nextgen QH / production metric consumption**. Do not use this page as an implementation plan.

There is no production cube in `nextgen_dbt/models/metrics/cubes/` that surfaces a p2p-filtered stablecoin transfer slice. Under the current flavor plan, that absence is intentional. Legacy emits `stablecoin_transfer_volume_p2p` via per-chain `fact_<chain>_p2p_stablecoin_transfers` upstream-filtered fact tables; nextgen keeps the underlying `labeled_transfer_type` labels available for analysis but does not plan a first-class `_p2p` metric cube.

## What `_p2p` Was

Legacy `_p2p` is a separate pipeline arm, not a filter on legacy `_all`.

- Legacy metric macro: `macros/stablecoins/stablecoin_metrics_p2p.sql`
- Legacy upstream fact: `fact_<chain>_p2p_stablecoin_transfers`
- Legacy output fact: `fact_<chain>_stablecoin_metrics_p2p`
- Core semantic: wallet / EOA-oriented stablecoin movement, excluding intra-CEX internal transfers.

The upstream p2p fact applies the transfer-type and wallet/contract filters before the metric macro aggregates. That makes `_p2p` materially different from `_all`, not just a consumer-side WHERE clause.

## Current Route Forward

No nextgen `_p2p` production cube is planned. The forward path is:

1. Ship paired `_raw` + `_scrubbed` columns for the supported stablecoin metrics.
2. Keep all wallet-dependent `labeled_transfer_type` values emitted in labeled views.
3. Remove `_p2p` metric-tier consumers from QH, metric catalog, parity tests, and production rollups during the Option C cleanup.
4. Preserve legacy `_p2p` facts on disk for historical reference and ad hoc analysis.

Consumers that need a rough p2p-style analysis can query `_raw` / labeled-view data with `labeled_transfer_type` filters, but that is **not** a parity guarantee and should not be documented as a replacement for legacy `_p2p`.

## Why It Was Not Carried Forward

The sunset decision is driven by the wallet-tagging dependency. `_p2p` depends on EOA / wallet classification, and the current `eoa_addresses`-derived `is_wallet` signal is not trusted enough to keep as a production metric semantic. Per Option C, wallet-dependent labels continue to emit, but metric-tier consumers of `_p2p` are dropped.

## Historical Rebuild Sketch If Re-Ratified

The following is retained only so future readers understand the shape that was considered. It is **not** the active plan.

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

**Historical sequencing**:

1. Rebuild wallet tagging from a higher-trust source and ratify that `_p2p` should return.
2. Land a contract-grain p2p cube and parity sibling.
3. Land chain-grain rollups for non-additive counts.
4. Reintroduce QH / catalog consumers explicitly; do not revive old consumers by default.

## Tracking

No active implementation tracking. Rebuild requires a new ratify pass after wallet tagging is trusted.

## Cross-refs

- Definition: [`../definitions/transfer_volume_p2p.md`](../definitions/transfer_volume_p2p.md)
- Legacy macro: `macros/stablecoins/stablecoin_metrics_p2p.sql`
- Historical nextgen helper: `nextgen_dbt/macros/comparison/legacy_p2p_filter.sql` (still extant, pending Option C cleanup)
- ~~Transitional comparison view~~ `vw_comparison_stablecoin_transfer_volume_p2p.sql` — ALREADY DELETED (the file is no longer in `models/quality_hub/comparison/`).
- Related gap: [`chain_grain_p2p_artemis_rollups.md`](chain_grain_p2p_artemis_rollups.md)
- ~~Phase 2 reference pattern~~ `parity_agg_daily_evm_token_supply.sql` — source file retired (parity cube replaced by paired `_raw` + `_scrubbed` columns on the production cube).
