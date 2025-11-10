{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        snowflake_warehouse="PLASMA",
    )
}}

{% set contract_address = var('contract_address', "") %}  

{{stablecoin_metrics_p2p("plasma", contract_address)}}