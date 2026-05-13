{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        snowflake_warehouse=var('provenance_warehouse', 'NEXTGEN_PROVENANCE_MEDIUM'),
    )
}}

-- Daily aggregated peer-to-peer YLDS metrics. Reads from
-- fact_provenance_p2p_stablecoin_transfers and groups by (date, from_address,
-- contract_address, symbol).

{% set contract_address = var('contract_address', "") %}

{{ stablecoin_metrics_p2p("provenance", contract_address) }}
