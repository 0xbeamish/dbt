{{
    config(
        snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL'),
        materialized="incremental",
        unique_key=["block_timestamp", "block_number", "contract_address", "address"],
        incremental_predicates = ["DBT_INTERNAL_DEST.address_prefix = DBT_INTERNAL_SOURCE.address_prefix"]
    )
}}

{{ evm_address_balances("tempo") }}
