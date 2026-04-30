--depends_on: {{ ref("fact_stellar_stablecoin_transfers") }}
{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "index", "token_address", "from_address", "to_address", "amount"],
        incremental_predicates = ["DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())"],
        snowflake_warehouse='STELLAR'
    )
}}

{% set contract_address = var('contract_address', "") %} 

{{ p2p_stablecoin_transfers("stellar", contract_address) }}