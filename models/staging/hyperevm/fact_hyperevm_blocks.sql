{{config(
    materialized="incremental", 
    snowflake_warehouse="HYPEREVM", 
    unique_key="block_number",
    tags=["realtime"],
    incremental_predicates = [
        "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -3, sysdate())"
    ]
    )
}}

{{ clean_goldsky_blocks("hyperevm", realtime=True) }}