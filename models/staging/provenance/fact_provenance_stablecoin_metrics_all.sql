{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        snowflake_warehouse=var('provenance_warehouse', 'NEXTGEN_PROVENANCE_MEDIUM'),
    )
}}

{% set contract_address = var('contract_address', "") %}

{{ stablecoin_metrics_all("provenance", contract_address) }}
