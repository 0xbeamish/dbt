{{ config(
    snowflake_warehouse="LINEA",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"]
) }}
{{ token_transfer_events('linea') }}
