{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "index"],
        snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL'),
        incremental_predicates = ["DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())"]
    )
}}

{% set contract_address = var('contract_address', "") %}

{{ p2p_stablecoin_transfers("tempo", contract_address) }}
