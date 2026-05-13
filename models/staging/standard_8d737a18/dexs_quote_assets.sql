{{
    config(
        materialized="incremental",
        snowflake_warehouse="STANDARD_8D737A18",
        unique_key=["date_day", "chain_name", "chain_id", "exchange_name", "quote_asset"]
    )
}}

with all_dex as (

SELECT
    block_timestamp::date as date_day,
    'base' as chain,
    platform as dex,
    CASE
      -- First identify USDT quote pairs (where USDT is being priced in something else)
      WHEN symbol_in = 'USDT' THEN 'USDT'
      WHEN symbol_out = 'USDT' THEN 'Quote assets for USDT'
      -- Then handle other major assets
      WHEN symbol_in IN ('USDC') THEN 'USDC'
      WHEN symbol_in IN ('WBTC', 'BTC', 'cbBTC') then 'WBTC'
      WHEN symbol_in IN ('WETH', 'ETH') then 'WETH'
      WHEN symbol_in IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') then 'SOL'
      WHEN symbol_in IN ('XAUt', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') then 'Gold'
      when symbol_in in ('USDe', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'sUSD', 'USDY') then 'Other stablecoins'
      ELSE 'Other crypto'
    END as quote_asset,
    sum(coalesce(amount_out_usd, amount_in_usd)) as volume,
    count(distinct tx_hash) as trades
  FROM {{ source('BASE_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
  --Filter out High volume MEV address: 0xf14149bde6f7e2573f38aceda6220d7dfff66592
  where origin_from_address not in ('0xf14149bde6f7e2573f38aceda6220d7dfff66592')
  and abs(
        ln(abs(coalesce(nullif(amount_in_usd, 0), 1))) / ln(10)
        - ln(abs(coalesce(nullif(amount_out_usd, 0), 1))) / ln(10)
    )
    < 2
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
      -- First identify USDT quote pairs (where USDT is being priced in something else)
      WHEN symbol_in = 'USDT' THEN 'USDT'
      WHEN symbol_out = 'USDT' THEN 'Quote assets for USDT'
      -- Then handle other major assets
      WHEN symbol_in IN ('USDC') THEN 'USDC'
      WHEN symbol_in IN ('WBTC', 'BTC', 'cbBTC') then 'WBTC'
      WHEN symbol_in IN ('WETH', 'ETH') then 'WETH'
      WHEN symbol_in IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') then 'SOL'
      WHEN symbol_in IN ('XAUt', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') then 'Gold'
      when symbol_in in ('USDe', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'sUSD', 'USDY') then 'Other stablecoins'
      ELSE 'Other crypto'
    END as quote_asset,
    sum(coalesce(amount_out_usd, amount_in_usd)) as volume,
    count(distinct tx_hash) as trades
  FROM {{ source('ETHEREUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
  where abs(
        ln(abs(coalesce(nullif(amount_in_usd, 0), 1))) / ln(10)
        - ln(abs(coalesce(nullif(amount_out_usd, 0), 1))) / ln(10)
    )
    < 2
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
      -- First identify USDT quote pairs (where USDT is being priced in something else)
      WHEN symbol_in = 'USDT' THEN 'USDT'
      WHEN symbol_out = 'USDT' THEN 'Quote assets for USDT'
      -- Then handle other major assets
      WHEN symbol_in IN ('USDC') THEN 'USDC'
      WHEN symbol_in IN ('WBTC', 'BTC', 'cbBTC') then 'WBTC'
      WHEN symbol_in IN ('WETH', 'ETH') then 'WETH'
      WHEN symbol_in IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') then 'SOL'
      WHEN symbol_in IN ('XAUt', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') then 'Gold'
      when symbol_in in ('USDe', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'sUSD', 'USDY') then 'Other stablecoins'
      ELSE 'Other crypto'
    END as quote_asset,
    sum(coalesce(amount_out_usd, amount_in_usd)) as volume,
    count(distinct tx_hash) as trades
  FROM {{ source('ARBITRUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
  where abs(
        ln(abs(coalesce(nullif(amount_in_usd, 0), 1))) / ln(10)
        - ln(abs(coalesce(nullif(amount_out_usd, 0), 1))) / ln(10)
    )
    < 2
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
      -- First identify USDT quote pairs (where USDT is being priced in something else)
      WHEN symbol_in = 'USDT' THEN 'USDT'
      WHEN symbol_out = 'USDT' THEN 'Quote assets for USDT'
      -- Then handle other major assets
      WHEN symbol_in IN ('USDC') THEN 'USDC'
      WHEN symbol_in IN ('WBTC', 'BTC', 'cbBTC') then 'WBTC'
      WHEN symbol_in IN ('WETH', 'ETH') then 'WETH'
      WHEN symbol_in IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') then 'SOL'
      WHEN symbol_in IN ('XAUt', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') then 'Gold'
      when symbol_in in ('USDe', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'sUSD', 'USDY') then 'Other stablecoins'
      ELSE 'Other crypto'
    END as quote_asset,
    sum(coalesce(amount_out_usd, amount_in_usd)) as volume,
    count(distinct tx_hash) as trades
  FROM {{ source('BSC_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
  where abs(
        ln(abs(coalesce(nullif(amount_in_usd, 0), 1))) / ln(10)
        - ln(abs(coalesce(nullif(amount_out_usd, 0), 1))) / ln(10)
    )
    < 2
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
      -- First identify USDT quote pairs (where USDT is being priced in something else)
      WHEN swap_from_symbol = 'USDT' THEN 'USDT'
      WHEN swap_to_symbol = 'USDT' THEN 'Quote assets for USDT'
      -- Then handle other major assets
      WHEN swap_from_symbol IN ('USDC') THEN 'USDC'
      WHEN swap_from_symbol IN ('WBTC', 'BTC', 'cbBTC') then 'WBTC'
      WHEN swap_from_symbol IN ('WETH', 'ETH') then 'WETH'
      WHEN swap_from_symbol IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') then 'SOL'
      WHEN swap_from_symbol IN ('XAUt', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') then 'Gold'
      when swap_from_symbol in ('USDe', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'sUSD', 'USDY') then 'Other stablecoins'
      ELSE 'Other crypto'
    END as quote_asset,
    sum(coalesce(swap_from_amount_usd, swap_to_amount_usd)) as volume,
    count(distinct tx_id) as trades
  FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
  -- Exclude pumpswap and pump.fun: these are pulled separately from fact_pumpswap_trades and fact_pumpfun_trades_full_history to avoid non-deterministic row selection in the QUALIFY clause
  where swap_program <> 'pumpswap' AND swap_program <> 'pump.fun'
  {% if is_incremental() %}
    and block_timestamp >= (select DATEADD('day', -3, max(date_day)) from {{ this }})
  {% endif %}
  group by 1,2,3,4
  union all
  select
    block_timestamp::date as date_day,
    'solana' as chain,
    'pumpswap' as dex,
     CASE
      -- First identify USDT quote pairs (where USDT is being priced in something else)
      WHEN upper(swap_from_symbol) = 'USDT' THEN 'USDT'
      WHEN upper(swap_to_symbol) = 'USDT' THEN 'Quote assets for USDT'
      -- Then handle other major assets
      WHEN upper(swap_from_symbol) IN ('USDC') THEN 'USDC'
      WHEN upper(swap_from_symbol) IN ('WBTC', 'BTC', 'cbBTC') then 'WBTC'
      WHEN upper(swap_from_symbol) IN ('WETH', 'ETH') then 'WETH'
      WHEN upper(swap_from_symbol) IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') then 'SOL'
      WHEN upper(swap_from_symbol) IN ('XAUT', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') then 'Gold'
      when upper(swap_from_symbol) in ('USDe', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'sUSD', 'USDY') then 'Other stablecoins'
      ELSE 'Other crypto'
    END as quote_asset,
    sum(coalesce(swap_from_amount_usd, swap_to_amount_usd)) as volume,
    count(distinct tx_id) as trades
  FROM {{ ref('fact_pumpswap_trades') }}
  where fee < 100
  {% if is_incremental() %}
    and block_timestamp >= (select DATEADD('day', -3, max(date_day)) from {{ this }})
  {% endif %}
  group by 1,2,3,4
  having quote_asset is not null and volume is not null
    union all
  select
    block_timestamp::date as date_day,
    'solana' as chain,
    'pump.fun' as dex,
     CASE
      -- First identify USDT quote pairs (where USDT is being priced in something else)
      WHEN upper(swap_from_symbol) = 'USDT' THEN 'USDT'
      WHEN upper(swap_to_symbol) = 'USDT' THEN 'Quote assets for USDT'
      -- Then handle other major assets
      WHEN upper(swap_from_symbol) IN ('USDC') THEN 'USDC'
      WHEN upper(swap_from_symbol) IN ('WBTC', 'BTC', 'cbBTC') then 'WBTC'
      WHEN upper(swap_from_symbol) IN ('WETH', 'ETH') then 'WETH'
      WHEN upper(swap_from_symbol) IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') then 'SOL'
      WHEN upper(swap_from_symbol) IN ('XAUT', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') then 'Gold'
      when upper(swap_from_symbol) in ('USDe', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'sUSD', 'USDY') then 'Other stablecoins'
      ELSE 'Other crypto'
    END as quote_asset,
    sum(coalesce(swap_from_amount_usd, swap_to_amount_usd)) as volume,
    count(distinct tx_id) as trades
  FROM {{ ref('fact_pumpfun_trades_full_history') }}
  {% if is_incremental() %}
    where block_timestamp >= (select DATEADD('day', -3, max(date_day)) from {{ this }})
  {% endif %}
  group by 1,2,3,4
  having quote_asset is not null and volume is not null
)

select
    date_day
    , chain as chain_name
    , case when chain like 'ethereum' then 1
        when chain like 'bsc' then 56
        when chain like 'base' then 8453
        when chain like 'arbitrum' then 42161
        when chain like 'solana' then 900
    end as chain_id
    , dex as exchange_name
    , quote_asset
    , volume as quote_volume_usd
    , trades
from all_dex
where volume < 10000000000
QUALIFY ROW_NUMBER() OVER (PARTITION BY date_day, chain_name, chain_id, exchange_name, quote_asset ORDER BY date_day DESC) = 1
