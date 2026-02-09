{{config(materialized="incremental", unique_key="address", snowflake_warehouse="SOLANA") }}
{{ distinct_eoa_addresses("solana") }}
