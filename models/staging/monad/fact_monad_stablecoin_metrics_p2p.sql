{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        snowflake_warehouse="MONAD",
    )
}}

{% set contract_address = var('contract_address', "") %}  

{{stablecoin_metrics_p2p("monad", contract_address)}}