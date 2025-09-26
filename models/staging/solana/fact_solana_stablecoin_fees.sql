{{ config(materialized="incremental", snowflake_warehouse="SOLANA", unique_key=["date"]) }}

{{ stablecoin_fees("solana") }}