{{ config(materialized="incremental", snowflake_warehouse="KATANA_SM", unique_key=["transaction_hash", "event_index"]) }}

{{ clean_dune_evm_events("katana") }}
