{{
    config(
        materialized="incremental",
        snowflake_warehouse="LIDO",
        database="lido",
        schema="raw",
        alias="fact_fees_revs_expenses",
        unique_key="date",
    )
}}

{# Two eras of Lido fee data:
   - Legacy (2020-12-19 to 2025-12-24): stETH minting to treasury address + raw MEV event logs
   - V2 events (2023-05-15 onward): ETHDistributed decoded events
   Cutover date: 2025-12-25 (first day legacy stops producing data).
   Both paths are preserved so a full-refresh rebuilds the complete history. #}

{% set cutover_date = '2025-12-25' %}

with daily_eth_price as (
    select date_trunc('day', hour) as date, avg(price) as price
    from {{ source('ETHEREUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    where symbol = 'ETH' and is_native = true
    group by 1
)
, steth_prices as (
    select hour, price
    from {{ source('ETHEREUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    where token_address = lower('0xae7ab96520DE3A18E5e111B5EaAb095312D7fE84')
)

-- LEGACY ERA: token transfers to treasury + raw MEV events (pre-cutover)
, legacy_fees as (
    select
        date(block_timestamp) as date
        , sum(raw_amount_precise::number / 1e18 / (f.treasury_fee_pct + f.insurance_fee_pct)) as total_staking_yield_native
        , sum(raw_amount_precise::number / 1e18 / (f.treasury_fee_pct + f.insurance_fee_pct) * p.price) as total_staking_yield_usd
        , avg(f.treasury_fee_pct) as treasury_fee_pct
        , avg(f.insurance_fee_pct) as insurance_fee_pct
        , avg(f.operators_fee_pct) as operators_fee_pct
    from {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }} t
    left join steth_prices p on date_trunc('hour', t.block_timestamp) = p.hour
    left join {{ ref('fact_lido_fee_split') }} f on t.block_timestamp::date = f.date
    where contract_address = lower('0xae7ab96520DE3A18E5e111B5EaAb095312D7fE84')
      and from_address = lower('0x0000000000000000000000000000000000000000')
      and to_address = lower('0x3e40d73eb977dc6a537af587d48316fee66e9c8c')
      and origin_function_signature <> lower('0xf98a4eca')
      and date(block_timestamp) < '{{ cutover_date }}'
      {% if is_incremental() %}
          and block_timestamp >= (select dateadd('day', -3, max(date)) from {{ this }})
      {% endif %}
    group by 1
)
, legacy_mev as (
    select
        date(l.block_timestamp) as date
        , sum(coalesce(pc_dbt_db.prod.HEX_TO_INT(data)::number, 0) / 1e18) as mev_priority_fees_native
        , sum(coalesce(pc_dbt_db.prod.HEX_TO_INT(data)::number, 0) / 1e18 * coalesce(p.price, 0)) as mev_priority_fees_usd
    from {{ source('ETHEREUM_FLIPSIDE', 'fact_event_logs') }} l
    left join {{ source('ETHEREUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }} p
        on p.hour = date_trunc('hour', l.block_timestamp) and p.symbol = 'ETH' and is_native = true
    where topics[0] = '0xd27f9b0c98bdee27044afa149eadcd2047d6399cb6613a45c5b87e6aca76e6b5'
      and date(l.block_timestamp) < '{{ cutover_date }}'
      {% if is_incremental() %}
          and l.block_timestamp >= (select dateadd('day', -3, max(date)) from {{ this }})
      {% endif %}
    group by 1
)
, legacy_combined as (
    select
        lf.date
        , 'ethereum' as chain
        , coalesce(lf.total_staking_yield_native, 0) - coalesce(lm.mev_priority_fees_native, 0) as cl_rewards_native
        , coalesce(lm.mev_priority_fees_native, 0) as el_rewards_native
        , coalesce(lf.total_staking_yield_native, 0) as total_staking_yield_native
        , coalesce(lf.total_staking_yield_usd, 0) - coalesce(lm.mev_priority_fees_usd, 0) as block_rewards_usd
        , coalesce(lm.mev_priority_fees_usd, 0) as mev_priority_fees_usd
        , coalesce(lf.total_staking_yield_usd, 0) as total_staking_yield_usd
        , lf.treasury_fee_pct
        , lf.insurance_fee_pct
        , lf.operators_fee_pct
    from legacy_fees lf
    left join legacy_mev lm on lf.date = lm.date
)

-- V2 ERA: ETHDistributed decoded events (post-cutover)
, v2_rewards as (
    select
        date(block_timestamp) as date
        , 'ethereum' as chain
        , sum(decoded_log:executionLayerRewardsWithdrawn::number / 1e18) as el_rewards_native
        , sum((
            decoded_log:postCLBalance::number
            - decoded_log:preCLBalance::number
            + decoded_log:withdrawalsWithdrawn::number
          ) / 1e18) as cl_rewards_native
        , sum((
            decoded_log:executionLayerRewardsWithdrawn::number
            + decoded_log:postCLBalance::number
            - decoded_log:preCLBalance::number
            + decoded_log:withdrawalsWithdrawn::number
          ) / 1e18) as total_staking_yield_native
    from {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    where contract_address = lower('0xae7ab96520DE3A18E5e111B5EaAb095312D7fE84')
      and event_name = 'ETHDistributed'
      and date(block_timestamp) >= '{{ cutover_date }}'
      {% if is_incremental() %}
          and block_timestamp >= (select dateadd('day', -3, max(date)) from {{ this }})
      {% endif %}
    group by 1, 2
)
, v2_priced as (
    select
        r.date
        , r.chain
        , r.cl_rewards_native
        , r.el_rewards_native
        , r.total_staking_yield_native
        , r.total_staking_yield_native * p.price as total_staking_yield_usd
        , r.cl_rewards_native * p.price as block_rewards_usd
        , r.el_rewards_native * p.price as mev_priority_fees_usd
    from v2_rewards r
    left join daily_eth_price p on p.date = r.date
)

-- UNION both eras
, all_eras as (
    select date, chain, cl_rewards_native, el_rewards_native, total_staking_yield_native,
           block_rewards_usd, mev_priority_fees_usd, total_staking_yield_usd,
           treasury_fee_pct, insurance_fee_pct, operators_fee_pct
    from legacy_combined

    union all

    select v.date, v.chain, v.cl_rewards_native, v.el_rewards_native, v.total_staking_yield_native,
           v.block_rewards_usd, v.mev_priority_fees_usd, v.total_staking_yield_usd,
           f.treasury_fee_pct, f.insurance_fee_pct, f.operators_fee_pct
    from v2_priced v
    left join {{ ref('fact_lido_fee_split') }} f on v.date = f.date
)

select
    d.date
    , 'ETH' as symbol
    , d.chain
    -- NATIVE
    , coalesce(d.cl_rewards_native, 0) as block_rewards_native
    , coalesce(d.el_rewards_native, 0) as mev_priority_fees_native
    , coalesce(d.total_staking_yield_native, 0) as total_staking_yield_native
    , coalesce(d.total_staking_yield_native, 0) * (coalesce(d.operators_fee_pct, 0.05) + coalesce(d.treasury_fee_pct, 0.05) + coalesce(d.insurance_fee_pct, 0)) as fees_native
    , coalesce(d.total_staking_yield_native, 0) * coalesce(d.operators_fee_pct, 0.05) as validator_fee_allocation_native
    , coalesce(d.total_staking_yield_native, 0) * (coalesce(d.treasury_fee_pct, 0.05) + coalesce(d.insurance_fee_pct, 0)) as treasury_fee_allocation_native
    , coalesce(d.total_staking_yield_native, 0) * (coalesce(d.treasury_fee_pct, 0.05) + coalesce(d.insurance_fee_pct, 0)) as protocol_revenue_native
    , coalesce(d.cl_rewards_native, 0) * 0.90 as primary_supply_side_revenue_native
    , coalesce(d.el_rewards_native, 0) * 0.90 as secondary_supply_side_revenue_native
    , coalesce(d.total_staking_yield_native, 0) * 0.90 as total_supply_side_revenue_native
    -- USD
    , coalesce(d.block_rewards_usd, 0) as block_rewards
    , coalesce(d.mev_priority_fees_usd, 0) as mev_priority_fees
    , coalesce(d.total_staking_yield_usd, 0) as total_staking_yield
    , coalesce(d.total_staking_yield_usd, 0) * (coalesce(d.operators_fee_pct, 0.05) + coalesce(d.treasury_fee_pct, 0.05) + coalesce(d.insurance_fee_pct, 0)) as fees
    , coalesce(d.total_staking_yield_usd, 0) * coalesce(d.operators_fee_pct, 0.05) as validator_fee_allocation
    , coalesce(d.total_staking_yield_usd, 0) * (coalesce(d.treasury_fee_pct, 0.05) + coalesce(d.insurance_fee_pct, 0)) as treasury_fee_allocation
    , coalesce(d.total_staking_yield_usd, 0) * (coalesce(d.treasury_fee_pct, 0.05) + coalesce(d.insurance_fee_pct, 0)) as protocol_revenue
    , coalesce(d.block_rewards_usd, 0) * 0.90 as primary_supply_side_revenue
    , coalesce(d.mev_priority_fees_usd, 0) * 0.90 as secondary_supply_side_revenue
    , coalesce(d.total_staking_yield_usd, 0) * 0.90 as total_supply_side_revenue
from all_eras d
