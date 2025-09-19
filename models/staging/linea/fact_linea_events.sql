{{ config(
    materialized="incremental",
    snowflake_warehouse="LINEA",
    unique_key=["transaction_hash", "event_index"],
    tags=["realtime"],
    incremental_predicates = [
        "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -3, sysdate())"
    ]
) }}

{{ clean_goldsky_events_v2('linea', realtime=True) }}
