{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        database="RESULTS",
        schema="EZ_METRICS",
        snowflake_warehouse="STABLECOIN_V2_LG_2",
        on_schema_change="append_new_columns",
        cluster_by=["date", "artemis_application_id"],
        tags=["ai_agent_enabled", "production"]
    )
}}

-- Per-address-per-day stablecoin metrics for YLDS with automatic Artemis
-- label enrichment. Mirrors the Tempo / Mantle / etc. ez_<chain>_stablecoin_metrics_by_address_with_labels
-- pattern. Macro reads:
--   * fact_provenance_stablecoin_balances        (per-address per-day balance)
--   * fact_provenance_stablecoin_metrics_all     (volume across all transfers)
--   * fact_provenance_stablecoin_metrics_artemis (volume excl. mev/cex/mm)
--   * fact_provenance_stablecoin_metrics_p2p     (true p2p volume)
--   * dim_provenance_eoa_addresses               (is_wallet flag)
--   * dim_all_addresses_labeled_gold filtered to chain='provenance'
--
-- Until dim_all_addresses_labeled_gold has Provenance entries, the label
-- joins return null and address rows fall through with raw volumes + null
-- labels. Adding label coverage is a separate follow-up.

{% set contract_address = var('contract_address', "") %}

{{ stablecoin_metrics_automatic_labels("provenance", contract_address) }}
