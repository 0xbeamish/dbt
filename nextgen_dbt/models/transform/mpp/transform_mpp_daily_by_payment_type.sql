{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_mpp_daily_by_payment_type",
    materialized="incremental",
    unique_key=["block_date", "payment_type"],
    incremental_strategy="merge",
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    database="TRANSFORM",
    schema="MPP",
    group="mpp"
) }}

{# Daily aggregation of MPP activity by payment type (Charge vs Session) #}

with charge_daily as (
    select
        block_date,
        'Charge' as payment_type,
        count(*) as txns,
        coalesce(sum(amount_usd), 0) as volume_usd,
        count(case when fraud_flag = 0 then 1 end) as real_txns,
        count(case when fraud_flag = 1 then 1 end) as gamed_txns,
        coalesce(sum(case when fraud_flag = 0 then amount_usd end), 0) as real_volume_usd,
        coalesce(sum(case when fraud_flag = 1 then amount_usd end), 0) as gamed_volume_usd,
        count(case when is_split then 1 end) as split_charge_txns,
        coalesce(sum(case when is_split then amount_usd end), 0) as split_charge_volume_usd
    from {{ ref('transform_mpp_txns') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1
),

session_daily as (
    select
        block_date,
        'Session' as payment_type,
        count(case when event_type = 'settled' then 1 end) as txns,
        coalesce(sum(case when event_type = 'settled' then settled_amount_usd end), 0) as volume_usd,
        count(case when event_type = 'settled' and fraud_flag = 0 then 1 end) as real_txns,
        count(case when event_type = 'settled' and fraud_flag = 1 then 1 end) as gamed_txns,
        coalesce(sum(case when event_type = 'settled' and fraud_flag = 0 then settled_amount_usd end), 0) as real_volume_usd,
        coalesce(sum(case when event_type = 'settled' and fraud_flag = 1 then settled_amount_usd end), 0) as gamed_volume_usd,
        0 as split_charge_txns,
        0 as split_charge_volume_usd
    from {{ ref('transform_mpp_sessions') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1
),

combined as (
    select * from charge_daily
    union all
    select * from session_daily
),

{{ mpp_qualified_participants(dimension_columns=['payment_type'], include_buyers=true, filter_fraud_flag=true) }}

select
    combined.block_date,
    combined.payment_type,
    combined.txns,
    combined.volume_usd,
    combined.real_txns,
    combined.gamed_txns,
    combined.real_volume_usd,
    combined.gamed_volume_usd,
    combined.split_charge_txns,
    combined.split_charge_volume_usd,
    coalesce(qs.qualified_sellers, 0) as qualified_sellers,
    coalesce(qb.qualified_buyers, 0) as qualified_buyers,
    coalesce(nqs.new_qualified_sellers, 0) as new_qualified_sellers,
    coalesce(nqb.new_qualified_buyers, 0) as new_qualified_buyers
from combined
left join mpp_daily_qualified_sellers qs on combined.block_date = qs.date and combined.payment_type = qs.payment_type
left join mpp_daily_qualified_buyers qb on combined.block_date = qb.date and combined.payment_type = qb.payment_type
left join mpp_new_qualified_sellers nqs on combined.block_date = nqs.date and combined.payment_type = nqs.payment_type
left join mpp_new_qualified_buyers nqb on combined.block_date = nqb.date and combined.payment_type = nqb.payment_type
