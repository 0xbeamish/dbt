{{ config(materialized="view", enabled=False) }}

{{ nft_trading_volume("flow") }}
