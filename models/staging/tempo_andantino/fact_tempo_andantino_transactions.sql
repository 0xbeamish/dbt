{{ config(
    materialized="incremental", 
    snowflake_warehouse="TEMPO_ANDANTINO", 
    unique_key=["transaction_hash"]
) }}

{{ clean_goldsky_transactions("tempo_andantino") }}