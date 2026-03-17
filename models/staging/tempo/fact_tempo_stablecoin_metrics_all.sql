{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL'),
    )
}}

{% set contract_address = var('contract_address', "") %}

{{ stablecoin_metrics_all("tempo", contract_address) }}
