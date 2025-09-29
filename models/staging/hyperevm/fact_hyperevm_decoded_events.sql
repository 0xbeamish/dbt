{{ config(
    materialized="incremental",
    snowflake_warehouse="HYPEREVM",
    unique_key=["transaction_hash", "event_index"],
    tags=["realtime"],
    incremental_predicates = [
        "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -3, sysdate())"
    ]
) }}

{{ decode_artemis_events("hyperevm", realtime=True) }}
