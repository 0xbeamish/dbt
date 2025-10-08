{{ config(
    snowflake_warehouse="AVALANCHE_MD", 
    materialized="incremental", 
    unique_key=["transaction_hash", "event_index"],
) }}
{{ token_transfer_events('avalanche') }}
