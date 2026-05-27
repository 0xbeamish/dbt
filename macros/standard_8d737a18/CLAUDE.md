# standard_8d737a18 — naming note

`standard_8d737a18` is an encoded **Tether** identifier. `8d737a18` is a customer/job id (NOT a token hash), reused as the suffix across every chain in the deliverable.

These macros belong to a **legacy Tether-customer pipeline** (`fact_<chain>_transfers_standard_8d737a18` plus the `agg_daily_stablecoin_breakdown_*_standard_8d737a18` bridge-supply aggregations). They drive broad multi-token transfer + bridge-supply feeds — independent of, and NOT scoped to, the `fact_<chain>_stablecoin_contracts` universe. Covered chains: aptos, celo, hyperevm, kaia, plasma, solana, ton.
