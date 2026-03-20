{{
    config(
        materialized='incremental',
        unique_key='block_date',
        incremental_strategy='merge',
        snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
        cluster_by=['block_date'],
        tags=["ez_metrics"],
    )
}}

{# Daily aggregation of all MPP activity: charges + sessions + fraud metrics #}

{% set lookback_days = 3 %}

with charge_daily as (
    select
        block_date,
        count(transaction_hash) as charge_txns,
        coalesce(sum(amount_usd), 0) as charge_volume_usd,
        count(case when fraud_flag = 0 then 1 end) as real_txns,
        count(case when fraud_flag = 1 then 1 end) as gamed_txns,
        coalesce(sum(case when fraud_flag = 0 then amount_usd end), 0) as real_volume_usd,
        coalesce(sum(case when fraud_flag = 1 then amount_usd end), 0) as gamed_volume_usd
    from {{ ref('fact_mpp_txns') }}
    {% if is_incremental() %}
        where block_date >= dateadd('day', -{{ lookback_days }}, current_date())
    {% endif %}
    group by 1
),

session_daily as (
    select
        block_date,
        count(case when event_type = 'channel_opened' then 1 end) as sessions_opened,
        count(case when event_type = 'settled' then 1 end) as settlements,
        count(case when event_type = 'channel_closed' then 1 end) as sessions_closed,
        coalesce(sum(case when event_type = 'settled' then settled_amount_usd end), 0) as session_volume_usd,
        coalesce(sum(case when event_type = 'channel_opened' then deposit_amount_usd end), 0) as session_deposits_usd
    from {{ ref('fact_mpp_sessions') }}
    {% if is_incremental() %}
        where block_date >= dateadd('day', -{{ lookback_days }}, current_date())
    {% endif %}
    group by 1
),

combined as (
    select
        coalesce(c.block_date, s.block_date) as block_date,
        coalesce(c.charge_txns, 0) as charge_txns,
        coalesce(c.charge_volume_usd, 0) as charge_volume_usd,
        coalesce(c.real_txns, 0) as real_txns,
        coalesce(c.gamed_txns, 0) as gamed_txns,
        coalesce(c.real_volume_usd, 0) as real_volume_usd,
        coalesce(c.gamed_volume_usd, 0) as gamed_volume_usd,
        coalesce(s.sessions_opened, 0) as sessions_opened,
        coalesce(s.settlements, 0) as settlements,
        coalesce(s.sessions_closed, 0) as sessions_closed,
        coalesce(s.session_volume_usd, 0) as session_volume_usd,
        coalesce(s.session_deposits_usd, 0) as session_deposits_usd
    from charge_daily c
    full outer join session_daily s on c.block_date = s.block_date
)

select
    block_date,
    'tempo' as chain,
    charge_txns,
    charge_volume_usd,
    real_txns,
    gamed_txns,
    real_volume_usd,
    gamed_volume_usd,
    case when charge_txns > 0 then gamed_txns::float / charge_txns else 0 end as percent_gamed_txns,
    case when charge_volume_usd > 0 then gamed_volume_usd / charge_volume_usd else 0 end as percent_gamed_volume,
    sessions_opened,
    settlements,
    sessions_closed,
    session_volume_usd,
    session_deposits_usd,
    -- Payment count: charges + settlements (not sessions_opened, which is a deposit event not a payment)
    charge_txns + settlements as total_txns,
    charge_volume_usd + session_volume_usd as total_volume_usd
from combined
