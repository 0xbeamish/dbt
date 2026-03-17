{{ config(snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL'), materialized="incremental", unique_key=["transaction_hash", "event_index", "trace_index"]) }}

{{ evm_address_credits("tempo") }}
