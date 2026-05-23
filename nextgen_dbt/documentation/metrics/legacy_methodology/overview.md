> **📍 Pipeline arms reference:** the canonical 3-arm framework (legacy `_all` + `_p2p` + `_artemis` as separate pipelines + nextgen `_raw` + `_scrubbed` flavors) lives at [`../pipeline_arms.md`](../pipeline_arms.md). The methodology described in this doc is the legacy `_all` arm (supply-side zeroing) + per-arm transfer tagging shared across `_all` and `_artemis` upstream. **`_p2p` and `_artemis` arms are SUNSET ENTIRELY in nextgen consumption** (Chris's ratify) — legacy facts retained on disk for historical reference only. **`_scrubbed` in nextgen mirrors `_all` arm methodology ONLY**, NOT `_artemis`. See [`../flavors/`](../flavors/) for nextgen design + [`../INDEX.md`](../INDEX.md) for navigation.

---

# Legacy methodology — overview

**Purpose:** the methodology paragraph + per-metric impact map for what legacy SQL actually does with premint/bridge dim tables.

**Source attribution:** Lens 1 (Peter) — archaeology findings on the legacy `_all` arm + cross-arm transfer-tagging shared at the upstream `fact_<chain>_stablecoin_transfers` layer.

---

## §1 — The methodology in one paragraph

Legacy stablecoin metrics apply two coordinated transformations against per-chain `fact_<chain>_stablecoin_premint_addresses` and (for ETH/tron) `fact_<chain>_stablecoin_bridge_addresses` dim tables, which enumerate addresses representing either (a) tokens minted but not yet released into circulation (**premint** — e.g., Tether treasury, crvUSD LLAMMA controllers, Ethena MintingV2 OFT) or (b) tokens locked on the source chain because they've been bridged elsewhere (**bridge** — e.g., USDT locked on ETH after bridging to Arbitrum / Polygon / Base / etc.).

On the **supply side**, [`stablecoin_metrics_automatic_labels`](../../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql) CASE-WHEN-zeroes the `stablecoin_supply` column of any (date, contract, address) row whose `address` appears in the chain's relevant dim tables, with a hardcoded exemption for the BSC-USD1 bridge pair (`0x47ac...6D503` / `0xc5f0...6409`); downstream `WHERE stablecoin_supply > 0` filters then drop these rows from `agg_daily_stablecoin_breakdown_with_labels_silver`, which is the legacy comparison-view source for `vw_comparison_stablecoin_supply.legacy` and `vw_comparison_stablecoin_tokenholder_count.legacy`.

On the **transfer side**, [`agg_chain_stablecoin_transfers`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql) flags every transfer originating-from a premint or bridge address as `is_mint` / `is_bridge_mint`, every transfer destined-to such an address as `is_burn` / `is_bridge_burn`, sets `transfer_volume = 0` for any tagged mint/burn row (bridge mints/burns retain transfer_volume on ETH per the macro's branching), and pushes `inflow = ±amount` for downstream net-supply-change tracking; the legacy source `fact_ethereum_stablecoin_metrics_all` then filters `WHERE transfer_volume > 0` ([`stablecoin_metrics_all.sql:16`](../../../../macros/stablecoins/stablecoin_metrics_all.sql)), propagating the exclusion into the comparison view's `transfer_volume_all`, `transfer_count`, and `dau` axes.

**Important arm distinction (per ratified design + [`../pipeline_arms.md`](../pipeline_arms.md)):** the `_all`/`_p2p`/`_artemis` arms are SEPARATE pipelines. The supply-side zeroing + transfer-tagging described above feeds the `_all` arm. The `_p2p` arm has its own upstream (`fact_<chain>_p2p_stablecoin_transfers`) with its own transfer-type subsetting. The `_artemis` arm has its own macro ([`stablecoin_metrics_artemis.sql`](../../../../macros/stablecoins/stablecoin_metrics_artemis.sql)) layering MEV exclusion + intra-CEX/MM same-app exclusion + rank-1 transfer collapse on top of the `_all` base. Nextgen `_scrubbed` mirrors only the `_all` arm methodology, not `_artemis` or `_p2p`.

Per-chain participation is non-uniform — ETH/tron apply BOTH bridge + premint, ten EVM/non-EVM chains apply premint-only, eight other EVM chains apply NEITHER and rely on canonical `from=0x0` / `to=0x0` mint detection (see [`per_chain_coverage_matrix.md`](per_chain_coverage_matrix.md)). Three known asymmetries exist between the labels-macro and transfers-macro coverage sets — empirically verified in [`asymmetries_verified.md`](asymmetries_verified.md) — that present a deliberate-divergence choice for the parity-cube fold-in.

---

## §2 — Two source-of-truth macros

| Path | Lines | What it does | Downstream |
|---|---|---|---|
| [`../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql`](../../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql) | 12-39 | CASE-WHEN zeros `stablecoin_supply` for premint+bridge addresses (per-chain dispatch). | Chain `ez_<chain>_stablecoin_metrics_by_address_with_labels.sql` (27 chain consumers) → `agg_daily_stablecoin_breakdown_with_labels_silver` |
| [`../../macros/stablecoins/agg_chain_stablecoin_transfers.sql`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql) | 379-425 (ETH branch); per-chain branches at lines 7 / 40 / 72 / 124 / 165 / 290 / 329 / 356 | Tags `is_mint` / `is_burn` / `is_bridge_mint` / `is_bridge_burn`; zeros `transfer_volume` on mint/burn. | `fact_<chain>_stablecoin_transfers` → `fact_<chain>_stablecoin_metrics_all` / `_artemis` / (p2p has separate upstream) |

Full verbatim snippets in [`supply_zeroing.md`](supply_zeroing.md) + [`transfer_tagging.md`](transfer_tagging.md). Pricing layer (shared across both supply + transfer paths via the CoinGecko-first waterfall) lives at [`pricing_waterfall.md`](pricing_waterfall.md) — covers the per-CG-id allowlist + `else 1` proxy + non-USD-peg / RWA coverage gaps.

---

## §3 — Per-metric impact map

| Legacy metric (comparison-view CTE) | File:line | Affected? | Mechanism |
|---|---|---|---|
| `stablecoin_supply` (`vw_comparison_stablecoin_supply.legacy`) | [`vw_comparison_stablecoin_supply.sql:47-58`](../../../models/quality_hub/comparison/vw_comparison_stablecoin_supply.sql) reads `agg_daily_stablecoin_breakdown_with_labels_silver` | **YES — directly.** | `stablecoin_metrics_automatic_labels.sql:12-39` CASE zeros supply for premint+bridge addresses. |
| `stablecoin_tokenholder_count` (`vw_comparison_stablecoin_tokenholder_count.legacy`) | [`vw_comparison_stablecoin_tokenholder_count.sql:46-57`](../../../models/quality_hub/comparison/vw_comparison_stablecoin_tokenholder_count.sql) reads same source, filters `WHERE stablecoin_supply > 0` | **YES — indirectly.** | Supply zeroing → `> 0` filter → row drops from holder count. |
| `stablecoin_transfer_volume_all` (`vw_comparison_stablecoin_transfer_volume_all.legacy`) | [`vw_comparison_stablecoin_transfer_volume_all.sql:40-48`](../../../models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_all.sql) reads `fact_ethereum_stablecoin_metrics_all` | **YES — directly.** | Transfers macro flags premint/bridge transfers as `is_mint`/`is_burn`/`is_bridge_*`; `transfer_volume = 0`; downstream `WHERE transfer_volume > 0` drops from aggregation. |
| `stablecoin_transfer_volume_p2p` (sunset per ratified design) | Comparison view `vw_comparison_stablecoin_transfer_volume_p2p.sql` has been DELETED from `models/quality_hub/comparison/`. Historically read `fact_ethereum_stablecoin_metrics_p2p`. | **`_p2p` arm uses different upstream.** | [`stablecoin_metrics_p2p.sql:6-27`](../../../../macros/stablecoins/stablecoin_metrics_p2p.sql) reads `fact_<chain>_p2p_stablecoin_transfers` (different upstream). SUNSET ENTIRELY in nextgen consumption per ratified design. |
| `stablecoin_transfer_volume_artemis` (sunset per ratified design) | reads `fact_<chain>_stablecoin_metrics_artemis` | **`_artemis` arm has its own filter chain.** | [`stablecoin_metrics_artemis.sql`](../../../../macros/stablecoins/stablecoin_metrics_artemis.sql) layers MEV exclusion + intra-CEX/MM same-app exclusion + rank-1 collapse on top of `_all` base. SUNSET ENTIRELY in nextgen; NOT inherited into `_scrubbed`. |
| `stablecoin_dau` (`vw_comparison_stablecoin_dau.legacy` + chain-grain re-derive in `agg_comparison_chain_date.sql`) | reads `fact_ethereum_stablecoin_metrics_all` | **YES — indirectly.** | Same filter chain — mint/burn rows have `transfer_volume = 0`, don't enter `_metrics_all`; DAU on post-zeroing dataset excludes mint-only-active addresses. (DAU comparison was re-pointed at `agg_daily_evm_token_address_metrics` cube; the exact line range in `agg_comparison_chain_date.sql` evolves with each PR.) |
| `stablecoin_transfer_count` (`stablecoin_daily_txns`) | same upstream as `_all` | **YES — indirectly.** | Same filter; txns counted only where `transfer_volume > 0`. |
| bridge-supply decomposition (`native_usd`, `not_issued_usd`, `bridged_usd`, `net_circulation_usd`) | [`agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql`](../../../../models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql) | **YES — definitionally.** | Entire model is derived from premint+bridge dim. NOT currently in comparison-view parity surface. |

---

## §4 — One subtle quirk + one hardcoded exemption

### Quirk: address-only match in supply zeroing

`stablecoin_metrics_automatic_labels.sql:15-23` (ETH/tron branch) and `:34` (10-chain elif) both use:

```sql
when lower(address) in (select lower(premint_address) from {{ref(...)}}) then 0
```

The IN-list is `address` ONLY — **not** `(address, contract_address)` as a pair. The dim tables are keyed on `(contract_address, premint_address)` but the CASE doesn't honor that pairing.

**Effect:** if address X is a premint for contract A, then ANY (date, contract, X) row gets zeroed where address = X — including holdings on contract B != A.

May be intentional (premint addresses are often institutional and treated specially across all stablecoins on the chain) or a legacy implementation quirk. Either way: it's the verbatim legacy behavior. Documented here so the parity-cube fold-in either mirrors this or surfaces a deliberate divergence.

### Exemption: hardcoded BSC-USD1 pair

`stablecoin_metrics_automatic_labels.sql:24-27`:

```sql
and not (
 lower(address) = lower('0x47ac0Fb4F2D84898e4D9E7b4DaB3C24507a6D503')
 and lower(contract_address) = lower('0xc5f0f7b66764F6ec8C8Dff7BA683102295E16409')
)
```

Address `0x47ac0Fb4F2D84898e4D9E7b4DaB3C24507a6D503` is in `FACT_ETHEREUM_STABLECOIN_BRIDGE_ADDRESSES` (BSC USDT-bridge). Contract `0xc5f0f7b66764F6ec8C8Dff7BA683102295E16409` is a different stablecoin (USD1, where this address holds actual circulating supply rather than bridge-reserve supply). The pair-match exemption preserves USD1 supply at that address even though the address is registered as a bridge for USDT.

Notable as the only `(address, contract)` pair-match in the macro — it's the inverse of the §4 quirk: here the pair-match IS used, deliberately, as an exception. Mirror this verbatim in any fold-in.

---

## Cross-references

- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- Per-file deep-dive: [`supply_zeroing.md`](supply_zeroing.md) + [`transfer_tagging.md`](transfer_tagging.md)
- Per-chain coverage matrix: [`per_chain_coverage_matrix.md`](per_chain_coverage_matrix.md)
- Asymmetries verified: [`asymmetries_verified.md`](asymmetries_verified.md)
- Per-chain dim-table refs: [`../dim_tables_by_chain/`](../dim_tables_by_chain/)
- Cross-chain anchor (Joanna): [`../cross_chain_anchor/`](../cross_chain_anchor/)
- Nextgen-side schema audit (Bolton): [`../nextgen_architecture/`](../nextgen_architecture/)
- Open questions for synthesis: [`../synthesis/open_questions.md`](../synthesis/open_questions.md)
- Nextgen ratified flavor design: [`../flavors/`](../flavors/)
