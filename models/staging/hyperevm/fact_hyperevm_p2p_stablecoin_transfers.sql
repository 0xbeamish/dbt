--depends_on: {{ ref("fact_hyperevm_stablecoin_transfers") }}
{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "index"],
        incremental_predicates = ["DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())"],
        snowflake_warehouse='HYPEREVM'
    )
}}

{% set contract_address = var('contract_address', "") %} 

{{ p2p_stablecoin_transfers("hyperevm", contract_address) }}