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


-- Consolidated protocol metrics to avoid multiple scans of protocol_revenue
daily_protocol_metrics as (
    select
        date,
        sum(protocol_amount_raw / pow(10, 18)) as protocol_revenue_zora,
        sum(protocol_amount_raw / pow(10, 18) * 100) as transaction_volume_zora,
        sum(protocol_amount_raw / pow(10, 18) * 3) as protocol_fees_zora,
        count(*) as launchpad_txns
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

-- Optimized creator metrics with consolidated logic
creator_metrics as (
    with daily_creators as (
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
    creator_classification as (
        select
            dc.date,
            dc.caller_address,
            case 
                when fs.first_seen_date = dc.date then 'new'
                when fs.first_seen_date < dc.date then 'returning'
            end as creator_type
        from daily_creators dc
        join first_seen_creator fs on fs.caller_address = dc.caller_address
    )
    select
        date,
        count(distinct case when creator_type = 'new' then caller_address end) as new_creators,
        count(distinct case when creator_type = 'returning' then caller_address end) as returning_creators
    from creator_classification
    group by date
),


-- Final metrics with optimized joins
final_metrics as (
    select
        da.date,
        -- Core activity metrics
        da.daily_active_creators,
        da.tokens_created,
        da.creator_coins_created,
        da.content_coins_created,
        da.unique_payout_recipients,
        da.unique_platform_referrers,
        
        -- Creator metrics
        coalesce(cm.new_creators, 0) as new_creators_per_day,
        coalesce(cm.returning_creators, 0) as returning_creators_per_day,
        
        -- Protocol revenue metrics
        coalesce(dpm.protocol_revenue_zora, 0) as protocol_revenue_zora,
        coalesce(dpm.transaction_volume_zora, 0) as transaction_volume_zora,
        coalesce(dpm.protocol_fees_zora, 0) as protocol_fees_zora,
        coalesce(dpm.launchpad_txns, 0) as launchpad_txns
        
    from daily_aggregates da
    left join creator_metrics cm on da.date = cm.date
    left join daily_protocol_metrics dpm on da.date = dpm.date
)

select * from final_metrics