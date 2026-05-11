{% docs stablecoin_metric_branches_overview %}
## Peg-currency caveat — applies to every stablecoin branch

`token_asset_class = 'stablecoin'` covers every peg target — USD-pegged (~91% of contracts), FX-pegged (EUR, GBP, JPY, IDR, BRL, TRY, SGD, …; ~9% of contracts), and commodity-backed (XAU / gold). FX-pegged tokens carry the correct `amount_usd` (CoinGecko's USD-denominated price × native amount), but their daily volume is driven by FX rates rather than stablecoin demand, so mixing them into headline "stablecoin volume" introduces FX-driven noise that most consumers don't expect.

**To restrict any branch to USD-pegged stablecoins**, filter `token_peg_currency = 'USD'` on the labeled view appropriate to your VM (`vw_evm_token_transfers_labeled`, `vw_svm_stablecoin_token_transfers_labeled`, and per-VM equivalents share the same `token_peg_currency` column shape — see `__per_vm_cubes_design.md` for the active set), or on the cube it feeds. The column is sourced from `gold_protocol_contracts.peg_currency` — populated for every stablecoin row, NULL on non-stablecoins, accepting the ISO 4217 codes documented in the dim's schema.yml.

A dedicated `usd_stablecoin_*` metric branch (filtered to `peg_currency = 'USD'` at the cube grain) is planned but not yet defined; until then the filter is consumer-applied.
{% enddocs %}

{% docs stablecoin_branch_all %}
**All-branch** stablecoin metrics include every transfer tagged `token_asset_class = 'stablecoin'` at the labeled view, minus the supply-impact `mint` and `burn` rows (which are tracked in the dedicated `mint_volume_*` / `burn_volume_*` columns and excluded from `transfer_volume_*` per legacy parity). The filter is `labeled_transfer_type NOT IN ('mint', 'burn')` — every other value emitted by `macros/evm/classify_labeled_transfer_type.sql` flows through. Post-PR #4111 the canonical 14-value enum is: `p2p`, `cex_deposit`, `cex_withdrawal`, `cex_internal`, `defi_deposit`, `defi_withdrawal`, `defi_internal`, `bridge_transfer`, `mint`, `burn`, `contract_to_contract`, `wallet_to_contract`, `contract_to_wallet`, `uncategorized` (else branch — should be empty in steady state). All-branch therefore includes 12 of those 14 values, including `cex_internal` (CEX-to-CEX flows) and `defi_internal` (DeFi-to-DeFi flows) — both legitimate intra-category economic activity that lands in headline `stablecoin_transfer_volume`. Use when you want "all stablecoin flow" without curation.

**Includes FX-pegged + commodity-backed contracts** — see the peg-currency caveat in `stablecoin_metric_branches_overview` for filtering to USD-only.
{% enddocs %}

{% docs stablecoin_branch_p2p %}
**P2P-branch** stablecoin metrics filter to `labeled_transfer_type = 'p2p'` only — EOA-to-EOA transfers with no intermediate contract. This is the "person-to-person" slice used for sybil-resistant DAU / organic-volume analysis. Excludes exchange, bridge, contract, and supply-impact flows by construction.

**Includes FX-pegged + commodity-backed contracts** — see the peg-currency caveat in `stablecoin_metric_branches_overview` for filtering to USD-only.
{% enddocs %}

{% docs stablecoin_branch_artemis %}
**Artemis-branch** stablecoin metrics apply the curated "organic-economic-activity" filter ratified under §A1 on 2026-04-23. The filter EXCLUDES MEV and intra-CEX / intra-market-maker activity using a two-sided check:

- `from_category_id != 'mev' AND to_category_id != 'mev'` (MEV exclusion)
- `NOT (from_sub_category_id IN ('cex','market_maker') AND to_sub_category_id IN ('cex','market_maker') AND from_application_id = to_application_id)` (two-sided intra-CEX / intra-MM exclusion)
- Mint / burn rows also excluded per all-branch semantic.

**No rank-1-per-tx collapse** — nextgen deprecates legacy's MEV-suppression artifact (one transfer per tx). All qualifying transfers aggregate honestly. Expect nextgen artemis to exceed legacy artemis by the volume of non-max transfers in multi-transfer txs; 30% tolerance on the parity test is the expected drift band (see §A1).

**Canonical view:** artemis-branch metrics are computed against the per-VM labeled view (`GOLD.EVM.VW_TOKEN_TRANSFERS_LABELED` for EVM; per-VM equivalents for SVM and the other VMs that have shipped per-VM cubes — see `__per_vm_cubes_design.md`), NOT the per-VM `agg_daily_*_token_transfer_metrics` cube. The §1.1 grain collapse dropped the label dims (`from_category_id`, `to_category_id`, `from_sub_category_id`, `to_sub_category_id`, `from_application_id`) required by the filter, so the cube cannot serve artemis reads. Cross-VM artemis aggregation is the consumer's UNION across per-VM labeled views. See `dim_metric_catalog` rows `artemis_stablecoin_*` for the canonical path.

**Includes FX-pegged + commodity-backed contracts** — see the peg-currency caveat in `stablecoin_metric_branches_overview` for filtering to USD-only.
{% enddocs %}
