{{
    config(
        materialized="incremental",
        unique_key=["address"],
        incremental_strategy="merge",
        snowflake_warehouse='LABELING',
    )
}}
{{ evm_get_all_addresses("avalanche") }}
