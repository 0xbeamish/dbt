{{
    config(
        materialized="incremental",
        snowflake_warehouse="RONIN",
        unique_key=["block_timestamp", "transaction_hash", "event_index"],
    )
}}

{{ clean_goldsky_erc20_transfers('ronin') }}