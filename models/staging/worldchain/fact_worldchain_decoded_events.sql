{{ config(
    materialized="incremental",
    snowflake_warehouse="ETHEREUM_LG",
    unique_key=["transaction_hash", "event_index"],
    incremental_predicates = [
        "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate())"
    ],
) }}

{{ decode_artemis_events("worldchain") }}
