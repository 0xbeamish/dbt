{{ config(materialized="incremental", unique_key=["transaction_hash", "event_index"], snowflake_warehouse='SONIC') }}

{{ clean_dune_evm_events("sonic") }}