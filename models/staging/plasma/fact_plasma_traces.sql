{{ config(
    materialized="incremental",
    unique_key="trace_id",
    snowflake_warehouse="PLASMA",
    incremental_predicates = [
        "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())"
    ]
) }}

{{ clean_goldsky_traces("plasma") }}
