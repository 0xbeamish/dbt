{{config(materialized="incremental", snowflake_warehouse="STABLECOIN_V2_LG_2", unique_key=["date_day", "chain_name", "exchange_name", "quote_asset"])}}

with 
coingecko_ids as (
    select coingecko_id, symbol
    from (
        values
        ('usd-coin', 'USDC')
        , ('tether', 'USDT')
        , ('paypal-usd', 'PYUSD')
        , ('global-dollar', 'USDG')
        , ('first-digital-usd', 'FDUSD')
        , ('agora-dollar', 'AUSD')
        , ('paxos-standard', 'USDP')
        , ('usd1-wlfi', 'USD1')
        , ('usdtb', 'USDtb')
    )t(coingecko_id, symbol)
)
, all_dex as (

SELECT 
    block_timestamp::date as date_day,
    'base' as chain,
    platform as dex,
    CASE 
      WHEN symbol_in IN ('USDC') THEN 'USDC'
      WHEN symbol_in IN ('USDT') THEN 'USDT'
      WHEN symbol_in IN ('PYUSD') THEN 'PYUSD'
      WHEN symbol_in IN ('USDG') THEN 'USDG'
      WHEN symbol_in IN ('FDUSD') THEN 'FDUSD'
      WHEN symbol_in IN ('AUSD') THEN 'AUSD'
      WHEN symbol_in IN ('USDP') THEN 'USDP'
      WHEN symbol_in IN ('USD1') THEN 'USD1'
      WHEN symbol_in IN ('USDtb') THEN 'USDtb'
    END as quote_asset,
    sum(coalesce(amount_out_usd, amount_in_usd)) as volume,
    count(distinct tx_hash) as trades
  FROM {{ source('BASE_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
  --Filter out High volume MEV address: 0xf14149bde6f7e2573f38aceda6220d7dfff66592
  where origin_from_address not in ('0xf14149bde6f7e2573f38aceda6220d7dfff66592')
    and symbol_in in (select symbol from coingecko_ids)
  {% if is_incremental() %}
    and block_timestamp >= (select DATEADD('day', -3, max(date_day)) from {{ this }})
  {% endif %}
  group by 1,2,3,4

  union all

  SELECT 
    block_timestamp::date as date_day,
    'ethereum' as chain,
    platform as dex,
    CASE 
      WHEN symbol_in IN ('USDC') THEN 'USDC'
      WHEN symbol_in IN ('USDT') THEN 'USDT'
      WHEN symbol_in IN ('PYUSD') THEN 'PYUSD'
      WHEN symbol_in IN ('USDG') THEN 'USDG'
      WHEN symbol_in IN ('FDUSD') THEN 'FDUSD'
      WHEN symbol_in IN ('AUSD') THEN 'AUSD'
      WHEN symbol_in IN ('USDP') THEN 'USDP'
      WHEN symbol_in IN ('USD1') THEN 'USD1'
      WHEN symbol_in IN ('USDtb') THEN 'USDtb'
    END as quote_asset,
    sum(coalesce(amount_out_usd, amount_in_usd)) as volume,
    count(distinct tx_hash) as trades
  FROM {{ source('ETHEREUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
  where symbol_in in (select symbol from coingecko_ids)
  {% if is_incremental() %}
    and block_timestamp >= (select DATEADD('day', -3, max(date_day)) from {{ this }})
  {% endif %}
  group by 1,2,3,4

  union all

  SELECT 
    block_timestamp::date as date_day,
    'arbitrum' as chain,
        platform as dex,
    CASE 
      WHEN symbol_in IN ('USDC') THEN 'USDC'
      WHEN symbol_in IN ('USDT') THEN 'USDT'
      WHEN symbol_in IN ('PYUSD') THEN 'PYUSD'
      WHEN symbol_in IN ('USDG') THEN 'USDG'
      WHEN symbol_in IN ('FDUSD') THEN 'FDUSD'
      WHEN symbol_in IN ('AUSD') THEN 'AUSD'
      WHEN symbol_in IN ('USDP') THEN 'USDP'
      WHEN symbol_in IN ('USD1') THEN 'USD1'
      WHEN symbol_in IN ('USDtb') THEN 'USDtb'
    END as quote_asset,
    sum(coalesce(amount_out_usd, amount_in_usd)) as volume,
    count(distinct tx_hash) as trades
  FROM {{ source('ARBITRUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
  where symbol_in in (select symbol from coingecko_ids)
  {% if is_incremental() %}
    and block_timestamp >= (select DATEADD('day', -3, max(date_day)) from {{ this }})
  {% endif %}
  group by 1,2,3,4



  union all

  SELECT 
    block_timestamp::date as date_day,
    'bsc' as chain,
    platform as dex,
    CASE 
      WHEN symbol_in IN ('USDC') THEN 'USDC'
      WHEN symbol_in IN ('USDT') THEN 'USDT'
      WHEN symbol_in IN ('PYUSD') THEN 'PYUSD'
      WHEN symbol_in IN ('USDG') THEN 'USDG'
      WHEN symbol_in IN ('FDUSD') THEN 'FDUSD'
      WHEN symbol_in IN ('AUSD') THEN 'AUSD'
      WHEN symbol_in IN ('USDP') THEN 'USDP'
      WHEN symbol_in IN ('USD1') THEN 'USD1'
      WHEN symbol_in IN ('USDtb') THEN 'USDtb'
    END as quote_asset,
    sum(coalesce(amount_out_usd, amount_in_usd)) as volume,
    count(distinct tx_hash) as trades
  FROM {{ source('BSC_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
  where symbol_in in (select symbol from coingecko_ids)
  {% if is_incremental() %}
    and block_timestamp >= (select DATEADD('day', -3, max(date_day)) from {{ this }})
  {% endif %}
  group by 1,2,3,4

  union all

  SELECT 
    block_timestamp::date as date_day,
    'solana' as chain,
    swap_program as dex,
    CASE 
      WHEN swap_from_symbol IN ('USDC') THEN 'USDC'
      WHEN swap_from_symbol IN ('USDT') THEN 'USDT'
      WHEN swap_from_symbol IN ('PYUSD') THEN 'PYUSD'
      WHEN swap_from_symbol IN ('USDG') THEN 'USDG'
      WHEN swap_from_symbol IN ('FDUSD') THEN 'FDUSD'
      WHEN swap_from_symbol IN ('AUSD') THEN 'AUSD'
      WHEN swap_from_symbol IN ('USDP') THEN 'USDP'
      WHEN swap_from_symbol IN ('USD1') THEN 'USD1'
      WHEN swap_from_symbol IN ('USDtb') THEN 'USDtb'
    END as quote_asset,
    sum(coalesce(swap_from_amount_usd, swap_to_amount_usd)) as volume,
    count(distinct tx_id) as trades
  FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
  where swap_from_symbol in (select symbol from coingecko_ids)
  {% if is_incremental() %}
    and block_timestamp >= (select DATEADD('day', -3, max(date_day)) from {{ this }})
  {% endif %}
  group by 1,2,3,4
  )

  select 
    date_day
    , chain as chain_name
    , dex as exchange_name
    , quote_asset
    , volume as quote_volume_usd
    , trades
  from all_dex
  where volume < 10000000000