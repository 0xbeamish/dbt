{{ config(materialized="incremental", snowflake_warehouse="PLASMA", unique_key=["transaction_hash", "event_index"]) }}

{{ decode_artemis_events("plasma") }}
