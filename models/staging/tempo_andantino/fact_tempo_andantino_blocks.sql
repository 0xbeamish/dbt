{{config(
    materialized="incremental", 
    snowflake_warehouse="TEMPO_ANDANTINO", 
    unique_key="block_number"
)}}

{{ clean_goldsky_blocks("tempo_andantino") }}