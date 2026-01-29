--depends_on: {{ ref("fact_polygon_stablecoin_transfers") }}
{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "index"],
        snowflake_warehouse="POLYGON_SM",
        incremental_predicates = ["DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())"]
    )
}}

{% set contract_address = var('contract_address', "") %} 

{{ p2p_stablecoin_transfers("polygon", contract_address) }}