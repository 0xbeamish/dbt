{{ 
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "trace_index"],
        snowflake_warehouse="ANALYTICS_XL"
    )
}}

{{ clean_dune_evm_native_token_transfers("kaia", "kaia") }}