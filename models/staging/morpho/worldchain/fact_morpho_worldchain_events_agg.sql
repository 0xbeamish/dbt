{{ config(
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "action"],
    incremental_strategy="merge",
    snowflake_warehouse="MORPHO",
) }}

{{ morpho_events_agg('worldchain', 'morpho') }}