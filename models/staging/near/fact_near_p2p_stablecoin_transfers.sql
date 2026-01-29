--depends_on: {{ ref("fact_near_stablecoin_transfers") }}
{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "index"],
        incremental_predicates = ["DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())"]
    )
}}

{{ p2p_stablecoin_transfers("near") }}