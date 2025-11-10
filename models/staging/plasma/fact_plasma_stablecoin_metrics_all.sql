{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        snowflake_warehouse="PLASMA",
    )
}}

{% set contract_address = var('contract_address', "") %} 

{{stablecoin_metrics_all("plasma", contract_address)}}