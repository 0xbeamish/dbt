{{ config(materialized="incremental", snowflake_warehouse="MONAD", unique_key=["transaction_hash", "event_index"]) }}

{{ clean_dune_evm_events("monad") }}