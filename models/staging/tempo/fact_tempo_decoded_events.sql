{{ config(
    materialized="incremental",
    snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL'),
    unique_key=["transaction_hash", "event_index"]
) }}

{{ decode_artemis_events("tempo") }}
