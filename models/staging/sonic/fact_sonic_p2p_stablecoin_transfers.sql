{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "index"],
        incremental_predicates = ["DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())"],
        snowflake_warehouse='SONIC'
    )
}}

{% set contract_address = var('contract_address', "") %} 

{{ p2p_stablecoin_transfers("sonic", contract_address) }}