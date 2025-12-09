{{ config(
    snowflake_warehouse="TEMPO_ANDANTINO", 
    materialized="incremental", 
    unique_key=["transaction_hash", "event_index"]
) }}

{{ token_transfer_events('tempo_andantino') }}