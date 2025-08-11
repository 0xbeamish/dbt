{{ config(materialized="incremental", unique_key="date", snowflake_warehouse='ZORA') }}

with coin_creations as (
    select
        block_timestamp,
        caller_address,
        payout_recipient_address,
        platform_referrer_address,
        coin_address,
        event_name
    from {{ ref('fact_zora_base_launchpad_events') }}
    {% if is_incremental() %}
        where block_timestamp >= (select dateadd(day, -30, max(date)) from {{ this }})
    {% endif %}
),

-- Get protocol revenue from CreatorCoinRewards events (no USD pricing)
protocol_revenue as (
    select
        date_trunc('day', block_timestamp) as date,
        decoded_log:protocolAmount::decimal(38,0) as protocol_amount_raw
    from {{ ref('fact_base_decoded_events') }}
    where
        topic_zero = lower('0xea92473287be4e55f8279d0b8395a45960a217ae2f1a76ac9cae84af58a751ed')
        and decoded_log_status = true
        {% if is_incremental() %}
            and block_timestamp >= (select dateadd(day, -30, max(date)) from {{ this }})
        {% endif %}
),

-- Pricing intentionally removed per request

daily_protocol_revenue as (
    select
        date,
        sum(protocol_amount_raw / pow(10, 18)) as protocol_revenue_zora
    from protocol_revenue
    group by date
),

daily_aggregates as (
    select
        date_trunc('day', block_timestamp) as date,
        
        -- Core Fundamental Metrics
        count(distinct coin_address) as tokens_created,
        count(distinct payout_recipient_address) as unique_payout_recipients,
        count(distinct platform_referrer_address) as unique_platform_referrers,
        
        -- Daily Active Addresses (Token Creators)
        count(distinct caller_address) as daily_active_creators,
        
        -- Creator vs Content Coins
        count(distinct case when event_name = 'CreatorCoinCreated' then coin_address end) as creator_coins_created,
        count(distinct case when event_name in ('CoinCreated', 'CoinCreatedV4') then coin_address end) as content_coins_created
        
    from coin_creations
    group by 1
),

daily_creators as (
    select distinct
        date_trunc('day', block_timestamp) as date,
        caller_address
    from coin_creations
),

first_seen_creator as (
    select
        caller_address,
        min(date) as first_seen_date
    from daily_creators
    group by caller_address
),

new_creators_per_day as (
    select
        dc.date,
        count(distinct dc.caller_address) as new_creators
    from daily_creators dc
    join first_seen_creator fs
      on fs.caller_address = dc.caller_address
     and fs.first_seen_date = dc.date
    group by dc.date
),

returning_creators_per_day as (
    select
        dc.date,
        count(distinct dc.caller_address) as returning_creators
    from daily_creators dc
    join first_seen_creator fs
      on fs.caller_address = dc.caller_address
    where dc.date > fs.first_seen_date
    group by dc.date
),

cumulative_metrics as (
    select
        da.date,
        da.daily_active_creators,
        da.tokens_created,
        da.creator_coins_created,
        da.content_coins_created,
        da.unique_payout_recipients,
        da.unique_platform_referrers,
        coalesce(nc.new_creators, 0) as new_creators_per_day,
        coalesce(rc.returning_creators, 0) as returning_creators_per_day,
        
        -- Protocol revenue metrics (no USD)
        coalesce(dpr.protocol_revenue_zora, 0) as protocol_revenue_zora
        
    from daily_aggregates da
    left join new_creators_per_day nc on da.date = nc.date
    left join returning_creators_per_day rc on da.date = rc.date
    left join daily_protocol_revenue dpr on da.date = dpr.date
)

select * from cumulative_metrics