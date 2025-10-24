{{ 
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "trace_index"],
        snowflake_warehouse="KAIA"
    )
}}

{{ clean_dune_evm_native_token_transfers("kaia", "kaia") }}