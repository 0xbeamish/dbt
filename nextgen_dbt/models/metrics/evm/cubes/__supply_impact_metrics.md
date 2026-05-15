{% docs mint_volume_doc %}
USD sum of transfers where `is_supply_increase_mint = TRUE` on `vw_evm_token_transfers_enriched` — new supply created via protocol mint (not bridge outflow). Aggregated at the cube's 5-dim grain; non-zero only for rows where `labeled_transfer_type IN ('mint','bridge_transfer')`. `mint_volume_native` is the same value in the token's native units (pre-USD conversion). Nextgen-only column — no legacy parity.
{% enddocs %}

{% docs burn_volume_doc %}
USD sum of transfers where `is_supply_decrease_burn = TRUE` — supply destroyed via protocol burn. Non-zero only for rows where `labeled_transfer_type = 'burn'`. `burn_volume_native` is the same in native units. Nextgen-only column.
{% enddocs %}

{% docs release_volume_doc %}
USD sum of transfers where `is_supply_increase_release = TRUE` — supply entering circulation via treasury unlock / bridge outflow / other protocol-authorized release events. `release_volume_native` is the same in native units. Nextgen-only column — no legacy parity.

**Exclusivity caveat (per Bolton SA5):** depending on chain-specific classification rules, a single transfer MAY have both `is_supply_increase_mint = TRUE` and `is_supply_increase_release = TRUE` (e.g., a bridge-mint event that creates new supply AND releases it from bridge custody in the same transfer). Do NOT sum `mint_volume_usd + release_volume_usd` without first verifying exclusivity for the relevant chain + transfer context.
{% enddocs %}

{% docs deposit_volume_doc %}
USD sum of transfers where `is_supply_decrease_deposit = TRUE` — supply leaving circulation via treasury lock / bridge inflow / other protocol-authorized deposit events. `deposit_volume_native` is the same in native units. Nextgen-only column — no legacy parity.

**Exclusivity caveat (per Bolton SA5):** a single transfer MAY have both `is_supply_decrease_burn = TRUE` and `is_supply_decrease_deposit = TRUE` depending on chain classification. Do NOT sum `burn_volume_usd + deposit_volume_usd` without verifying exclusivity.
{% enddocs %}
