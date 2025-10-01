{{ 
    config(
        snowflake_warehouse="POLYGON", 
        materialized="incremental", 
        unique_key=["transaction_hash", "event_index"],
        incremental_predicates = [
            "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -3, sysdate())"
        ]
    ) 
}}    

{{ clean_flipside_evm_events('polygon') }}
