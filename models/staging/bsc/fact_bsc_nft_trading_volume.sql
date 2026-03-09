{{ config(materialized="table", snowflake_warehouse="BSC") }} {{ nft_trading_volume("bsc") }}
