{{ config(
    snowflake_warehouse="ARBITRUM_LG", 
    materialized="incremental", 
    unique_key=["transaction_hash", "event_index"],
    tags=["realtime"],
    group="realtime",
    incremental_predicates = [
        "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -3, sysdate())"
    ]
) }}
{{ token_transfer_events('arbitrum', realtime=True) }}
