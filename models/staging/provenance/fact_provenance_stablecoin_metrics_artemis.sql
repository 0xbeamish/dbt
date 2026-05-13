{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        snowflake_warehouse=var('provenance_warehouse', 'NEXTGEN_PROVENANCE_MEDIUM'),
    )
}}

-- Stablecoin metrics filtered to artemis-classified counterparties.
-- For Provenance specifically: until dim_all_addresses_labeled_gold has
-- entries with chain='provenance', the label join is empty and every
-- address falls into the 'other'/'other' bucket. With no addresses
-- classified as 'mev', 'cex', or 'market_maker', no rows get filtered out
-- and this output will closely track stablecoin_metrics_all. Once Figure-
-- known counterparties get classified in the labels table, this becomes
-- the artemis-curated volume slice.

{% set contract_address = var('contract_address', "") %}

{{ stablecoin_metrics_artemis("provenance", contract_address) }}
