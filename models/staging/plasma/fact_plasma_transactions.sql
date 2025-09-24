{{ config(materialized="incremental", snowflake_warehouse="PLASMA", unique_key=["transaction_hash"]) }}

{{ clean_goldsky_transactions("plasma") }}