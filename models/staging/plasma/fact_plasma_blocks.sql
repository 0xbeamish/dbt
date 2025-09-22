{{config(
    materialized="incremental", 
    snowflake_warehouse="PLASMA", 
    unique_key="block_number"
)}}

{{ clean_goldsky_blocks("plasma") }}