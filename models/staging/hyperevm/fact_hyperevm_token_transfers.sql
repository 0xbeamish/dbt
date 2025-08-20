{{ config(snowflake_warehouse="ANALYTICS_XL", materialized="incremental", unique_key=["transaction_hash", "event_index"]) }}
{{ token_transfer_events('hyperevm') }}
