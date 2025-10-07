{{ 
    config(
        snowflake_warehouse="POLYGON", 
        materialized="incremental", 
        unique_key=["transaction_hash", "event_index"],
        incremental_predicates = [
            "DBT_INTERNAL_DEST.block_timestamp >= '2025-08-15'"
        ]
    ) 
}}

{{ decode_artemis_events('polygon') }}

