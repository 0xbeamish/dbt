{{ config(materialized="table", snowflake_warehouse="HYPEREVM", unique_key=["transaction_hash", "event_index"]) }}

{{ decode_artemis_events("hyperevm") }}
