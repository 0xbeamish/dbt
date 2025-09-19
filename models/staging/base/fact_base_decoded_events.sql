{{ config(
    snowflake_warehouse="BASE_MD",
    materialized="incremental", 
    unique_key=["transaction_hash", "event_index"],
    tags=["realtime"],
    incremental_predicates = [
        "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -3, sysdate())"
    ]
) }}

{{ decode_artemis_events('base', realtime=True) }}
