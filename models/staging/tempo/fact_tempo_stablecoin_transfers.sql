{{ config(
    materialized="incremental",
    snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL'),
    unique_key=["tx_hash", "index"],
) }}

{% set contract_address = var('contract_address', "") %}

{{ agg_chain_stablecoin_transfers("tempo", contract_address) }}
