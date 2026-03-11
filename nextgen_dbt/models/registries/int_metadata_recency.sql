{{ config(
    materialized='incremental',
    unique_key=["dimension_name", "consumer_model"],
    incremental_strategy="merge",
    merge_exclude_columns=["synced_through_ts", "last_synced_at"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="CORE",
    schema="REGISTRIES",
    alias="metadata_recency",
    tags=["registry", "protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_registries", false),
    group="registries"
) }}

-- Tracks how current each consuming model is with respect to upstream dimensions.
-- Each row represents one consumer-dimension relationship.
--
-- Used by compile-time detection macros to identify newly registered dimension entries
-- that haven't been processed yet (effective_start_ts > synced_through_ts).
--
-- OWNERSHIP:
--   This model only INSERTs new consumer-dimension pairs with epoch defaults.
--   synced_through_ts and last_synced_at are owned by the post-hook on consuming
--   models (e.g. decoded_events) — they are the only thing that updates these columns.
--
--   merge_exclude_columns ensures a re-run of this model never overwrites real values
--   with the epoch defaults. Without it, `dbt run -s int_metadata_recency` would reset
--   both columns to '1970-01-01', making it look like consumers never ran.
--
--   full_refresh is disabled for the same reason (same pattern as SCD2 dimensions).
--
-- To add a new consumer-dimension pair: add a row to the SELECT below and run this model.

select
    'events_metadata' as dimension_name,
    'decoded_events' as consumer_model,
    '1970-01-01'::timestamp_ntz as synced_through_ts,
    '1970-01-01'::timestamp_ntz as last_synced_at
