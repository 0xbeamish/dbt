{{
    config(
        materialized="incremental",
        snowflake_warehouse="RONIN",
        unique_key=["block_timestamp", "transaction_hash"],
    ) 
}}

{{ clean_goldsky_transactions("ronin") }}