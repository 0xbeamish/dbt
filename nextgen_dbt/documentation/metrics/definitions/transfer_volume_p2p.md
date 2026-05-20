> **⚠️ SUNSET STATUS:** the `_p2p` pipeline arm is **SUNSET ENTIRELY in nextgen consumption** per ratified design (2026-05-18 ratify). Legacy `fact_<chain>_stablecoin_metrics_p2p` table remains on disk for historical reference; no nextgen mirror is planned. The wallet-tagging trust concern that drove the sunset (`is_wallet` derived from `eoa_addresses` join) is documented at [`../wallet_label_utilization_audit.md`](../wallet_label_utilization_audit.md). Rebuild trigger: when wallet tagging is regenerated from a higher-trust source. See [`../pipeline_arms.md`](../pipeline_arms.md) for the 3-arm framework + sunset implications.

---

# `stablecoin_transfer_volume_p2p`

Peer-to-peer stablecoin transfer volume — gross `_all` volume minus contract-mediated transfers (transfers where either side is a smart contract address, including CEX deposit/withdraw flows, DEX pool legs, multisigs). Legacy reads a *different upstream fact table* than the `_all` arm — the `_p2p` arm is a SEPARATE pipeline arm, not a filter on the shared base.

## Legacy `_p2p` arm

Source: [`macros/stablecoins/stablecoin_metrics_p2p.sql:1-67`](../../../macros/stablecoins/stablecoin_metrics_p2p.sql) — per-chain macro invoked by `fact_<chain>_stablecoin_metrics_p2p`.

**Critical difference from `_all` arm**: this macro reads `fact_<chain>_p2p_stablecoin_transfers` — a *pre-filtered* fact table — not the same `fact_<chain>_stablecoin_transfers` that backs the `_all` arm. The p2p filter has already been applied upstream by the per-chain p2p staging models:

```sql
-- macros/stablecoins/stablecoin_metrics_p2p.sql:13-18, token_address as contract_address, symbol, amount_usd as transfer_volume, to_address
from {{ ref("fact_" ~ chain ~ "_p2p_stablecoin_transfers") }} t
left join {{ ref( "fact_" ~ chain ~ "_stablecoin_contracts") }} c
```

Aggregation pattern is otherwise identical to `_all` — `SUM(transfer_volume)` per (date, from_address, contract) with `amount_usd > 0`.

The `_p2p` filter signature (applied upstream in `fact_<chain>_p2p_stablecoin_transfers`):
- Transfer-type subset: `p2p` + `cex_deposit` + `cex_withdrawal`
- Excludes `cex_internal` (tx-level intra-CEX same-app filter)

Empirical magnitude (USDe ETH 2026-05-16): legacy `_p2p` = $16.6M (~4% of `_all` baseline $409.8M). Transfer-type subset is small relative to `_all`.

## Nextgen — NO mirror (sunset)

Per ratified design ratify: the `_p2p` arm is sunset entirely from nextgen consumption. No nextgen cube or column mirrors legacy `_p2p`.

**Why sunset:** the `_p2p` semantic depends on the `is_wallet` flag derived from the `eoa_addresses` LEFT JOIN, and the wallet tagging in `eoa_addresses` is currently untrusted (see [`../wallet_label_utilization_audit.md`](../wallet_label_utilization_audit.md) for the Option C ratify covering all 8 wallet-dependent `labeled_transfer_type` values).

**Sunset cleanup status** (as of 2026-05-20):
- ✅ `vw_comparison_stablecoin_transfer_volume_p2p.sql` — deleted from `models/quality_hub/comparison/`
- ✅ `p2p_supply_usd`, `p2p_supply_native`, `p2p_holder_count` columns — removed from supply cubes (PR #4736)
- ✅ `eoa_addresses` LEFT JOIN — removed from supply cubes (PR #4736)
- 📋 `vw_evm_p2p_transfer_metrics.sql` — STILL EXISTS at `nextgen_dbt/models/metrics/evm/`
- 📋 `macros/comparison/legacy_p2p_filter.sql` — STILL EXISTS
- 📋 6 `p2p_stablecoin_*` entries in `nextgen_dbt/models/metrics/seeds/metric_catalog_seed.csv` — STILL PRESENT
- 📋 `_p2p` branch in `macros/comparison/compare_stablecoin_volume_for_branch.sql` — STILL PRESENT

**What stays:** legacy `fact_<chain>_stablecoin_metrics_p2p` table remains on disk. The 4 labeled-view `eoa_addresses` joins stay (load-bearing for `labeled_transfer_type` classification — see [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" for the canonical EOA-join verdict per PR #4736). The 8 wallet-dependent `labeled_transfer_type` labels continue to emit per Option C.

**Consumer rewrite recipe:** queries that previously filtered legacy `_p2p` can re-derive an approximate equivalent from nextgen `_raw` by filtering `labeled_transfer_type IN ('p2p', 'cex_deposit', 'cex_withdrawal')`. Quality depends on wallet tagging trust; not a 1:1 replacement.

## Rebuild path

When `eoa_addresses` is regenerated from a higher-trust source (Etherscan tags, third-party labeling service), a new ratify pass can re-introduce a nextgen `_p2p` cube via standard PR flow. No rebuild planned in the near term.

## Status

**SUNSET** (Chris's ratify ratify, 2026-05-18). No nextgen consumption. Legacy facts on disk for historical reference only.

## Cross-refs

- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- Wallet label sunset audit (Option C): [`../wallet_label_utilization_audit.md`](../wallet_label_utilization_audit.md)
- EOA partial drop verdict: [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment"
- `_p2p`/`_artemis` consumption inventory: [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md)
- Sunset decisions log: [`../flavors/decisions_log.md`](../flavors/decisions_log.md) (canonical) + [`../sunset_decisions_log.md`](../sunset_decisions_log.md) (chronological)
- Filter macro (now-retiring): `nextgen_dbt/macros/comparison/legacy_p2p_filter.sql`
