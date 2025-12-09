{{ config(snowflake_warehouse="TEMPO_ANDANTINO", materialized="incremental", unique_key=["transaction_hash", "event_index", "trace_index"])}}

{{ evm_address_credits("tempo_andantino") }}