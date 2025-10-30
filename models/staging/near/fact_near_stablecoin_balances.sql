{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        snowflake_warehouse="CELO_LG",
    )
}}

{% set contract_address = var('contract_address', "") %} 

{{ stablecoin_balances("near", contract_address) }}