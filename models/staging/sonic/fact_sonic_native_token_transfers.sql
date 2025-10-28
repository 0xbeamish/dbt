{{ config(
    materialized="incremental", 
    unique_key=["transaction_hash", "trace_index"], 
    snowflake_warehouse="SONIC"
) }}

{{ clean_dune_evm_native_token_transfers('sonic', 'sonic-3') }}