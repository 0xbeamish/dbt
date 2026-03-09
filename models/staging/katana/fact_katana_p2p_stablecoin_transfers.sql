{{
    config(
        materialized="incremental",
        snowflake_warehouse="KATANA_SM",
        unique_key=["tx_hash", "index"],
        incremental_predicates = ["DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())"]
    )
}}

{% set contract_address = var('contract_address', "") %} 

{{ p2p_stablecoin_transfers("katana", contract_address) }}