{{ config(materialized="incremental", snowflake_warehouse="HYPERLIQUID", unique_key=["transaction_hash"]) }}

{{ clean_goldsky_transactions("hyperevm") }}