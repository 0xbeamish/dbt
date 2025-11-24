{{ config(snowflake_warehouse="MONAD", materialized="incremental", unique_key=["transaction_hash", "event_index"]) }}

{{ decode_artemis_events('monad') }}