{{ config(materialized="incremental", incremental_strategy="merge", snowflake_warehouse="SOLANA", unique_key=["date"]) }}

{{ stablecoin_fees("solana") }}