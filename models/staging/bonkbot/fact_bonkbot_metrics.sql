{{
    config(
        materialized='incremental',
        unique_key='date',
        incremental_strategy='merge',
        cluster_by=['date'],
        snowflake_warehouse='BONKBOT'
    )
}}

with bounds as (
  select coalesce(max(date) - 2, date('2023-08-16')) as start_date
  from {{ this }}
),

bonk_burns as (
  select 
    block_timestamp::date as date, 
    sum(burn_amount) / 1e5 as bonk_burned
  from {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_burn_actions') }}
  where mint = 'DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263'
    and burn_authority = 'ZG98FUCjb8mJ824Gbs6RsgVmr1FhXb2oNiJHa2dwmPd'
    {% if is_incremental() %}
      and block_timestamp::date >= (select start_date from bounds)
    {% else %}
      and block_timestamp::date >= date('2023-08-16')
    {% endif %}
  group by 1
),

overall_burns as (
  select 
    block_timestamp::date as date, 
    sum(burn_amount) / 1e5 as bonk_burned
  from {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_burn_actions') }}
  where mint = 'DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263'
    {% if is_incremental() %}
      and block_timestamp::date >= (select start_date from bounds)
    {% else %}
      and block_timestamp::date >= date('2023-08-16')
    {% endif %}
  group by 1
),

bonk_buybacks as (
  select 
    block_timestamp::date as date,
    sum(swap_to_amount_usd) as bonk_buyback_usd
  from {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
  where swapper = 'ZG98FUCjb8mJ824Gbs6RsgVmr1FhXb2oNiJHa2dwmPd'
    and swap_to_mint = 'DezXAZ8z7PnrnRJjz3wXBoRgixCa6xjnB7YaB1pPB263'
    {% if is_incremental() %}
      and block_timestamp::date >= (select start_date from bounds)
    {% else %}
      and block_timestamp::date >= date('2023-08-16')
    {% endif %}
  group by 1
),

transfers as (
  select 
    block_timestamp::date as date, 
    mint as token_address,
    approx_count_distinct(tx_from) as dau,
    count(*) as txns
  from {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
  where tx_to = 'ZG98FUCjb8mJ824Gbs6RsgVmr1FhXb2oNiJHa2dwmPd'
    {% if is_incremental() %}
      and block_timestamp::date >= (select start_date from bounds)
    {% else %}
      and block_timestamp::date >= date('2023-08-16')
    {% endif %}
  group by 1, 2
),

bonk_bot_inflows as (
  select
    t.date,
    sum(t.amount * coalesce(p.daily_price, 0)) as bonk_bot_inflow_usd
  from (
    select 
      block_timestamp::date as date, 
      mint as token_address,
      amount
    from {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
    where tx_to = 'ZG98FUCjb8mJ824Gbs6RsgVmr1FhXb2oNiJHa2dwmPd'
      {% if is_incremental() %}
        and block_timestamp::date >= (select start_date from bounds)
      {% else %}
        and block_timestamp::date >= date('2023-08-16')
      {% endif %}
  ) t
  left join (
    select
      date_trunc('day', hour) as price_date,
      token_address,
      avg(price) as daily_price
    from {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    where blockchain = 'solana'
      {% if is_incremental() %}
        and date_trunc('day', hour) >= (select start_date from bounds)
      {% else %}
        and date_trunc('day', hour) >= date('2023-08-16')
      {% endif %}
    group by 1, 2
  ) p
    on t.token_address = p.token_address and t.date = p.price_date
  where (t.amount * coalesce(p.daily_price, 0)) < 10000
  group by 1
),

all_dates as (
  select date
  from {{ ref('dim_date_spine') }}
  where date >= (
    {% if is_incremental() %} (select start_date from bounds) {% else %} date('2023-08-16') {% endif %}
  )
  and date <= to_date(sysdate())
)

select
  d.date,
  coalesce(b.bonk_burned, 0)  as bonk_burned,
  coalesce(ob.bonk_burned, 0) as overall_bonk_burned,
  coalesce(bb.bonk_buyback_usd, 0) as bonk_buyback,
  coalesce(t.dau, 0)  as dau,
  coalesce(t.txns, 0) as txns,
  coalesce(i.bonk_bot_inflow_usd, 0) as fees,
  coalesce(i.bonk_bot_inflow_usd, 0) * 100 as volume
from all_dates d
left join bonk_burns       b  on d.date = b.date
left join bonk_buybacks    bb on d.date = bb.date
left join overall_burns    ob on d.date = ob.date
left join (
  select date, sum(dau) as dau, sum(txns) as txns
  from transfers
  group by 1
) t on d.date = t.date
left join bonk_bot_inflows i  on d.date = i.date
order by d.date