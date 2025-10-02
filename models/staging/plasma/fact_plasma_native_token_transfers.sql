{{ 
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "trace_index"],
        snowflake_warehouse="PLASMA"
    )
}}

{{ clean_goldsky_evm_native_token_transfers("plasma", "plasma") }}
