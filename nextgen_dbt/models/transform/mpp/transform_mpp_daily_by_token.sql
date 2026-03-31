{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_mpp_daily_by_token",
    materialized="incremental",
    unique_key=["block_date", "token_address"],
    incremental_strategy="merge",
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    database="TRANSFORM",
    schema="MPP",
    group="mpp"
) }}

{# Daily aggregation of MPP activity by token address #}

with charge_daily as (
    select
        block_date,
        token_address,
        count(*) as charge_txns,
        coalesce(sum(amount_usd), 0) as charge_volume_usd,
        count(case when fraud_flag = 0 then 1 end) as real_txns,
        count(case when fraud_flag = 1 then 1 end) as gamed_txns,
        coalesce(sum(case when fraud_flag = 0 then amount_usd end), 0) as real_volume_usd,
        coalesce(sum(case when fraud_flag = 1 then amount_usd end), 0) as gamed_volume_usd,
        count(case when is_split then 1 end) as split_charge_txns,
        coalesce(sum(case when is_split then amount_usd end), 0) as split_charge_volume_usd
    from {{ ref('transform_mpp_txns') }}
    where token_address is not null
        and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1, 2
),

session_daily as (
    select
        block_date,
        token_address,
        count(case when event_type = 'settled' then 1 end) as session_txns,
        coalesce(sum(case when event_type = 'settled' then settled_amount_usd end), 0) as session_volume_usd,
        count(case when event_type = 'settled' and fraud_flag = 0 then 1 end) as session_real_txns,
        count(case when event_type = 'settled' and fraud_flag = 1 then 1 end) as session_gamed_txns,
        coalesce(sum(case when event_type = 'settled' and fraud_flag = 0 then settled_amount_usd end), 0) as session_real_volume_usd,
        coalesce(sum(case when event_type = 'settled' and fraud_flag = 1 then settled_amount_usd end), 0) as session_gamed_volume_usd
    from {{ ref('transform_mpp_sessions') }}
    where token_address is not null
        and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1, 2
),

combined as (
    select
        coalesce(c.block_date, s.block_date) as block_date,
        coalesce(c.token_address, s.token_address) as token_address,
        coalesce(c.charge_txns, 0) as charge_txns,
        coalesce(c.charge_volume_usd, 0) as charge_volume_usd,
        coalesce(s.session_txns, 0) as session_txns,
        coalesce(s.session_volume_usd, 0) as session_volume_usd,
        coalesce(c.real_txns, 0) + coalesce(s.session_real_txns, 0) as total_real_txns,
        coalesce(c.gamed_txns, 0) + coalesce(s.session_gamed_txns, 0) as total_gamed_txns,
        coalesce(c.real_volume_usd, 0) + coalesce(s.session_real_volume_usd, 0) as total_real_volume_usd,
        coalesce(c.gamed_volume_usd, 0) + coalesce(s.session_gamed_volume_usd, 0) as total_gamed_volume_usd,
        coalesce(c.charge_txns, 0) + coalesce(s.session_txns, 0) as total_txns,
        coalesce(c.charge_volume_usd, 0) + coalesce(s.session_volume_usd, 0) as total_volume_usd,
        coalesce(c.split_charge_txns, 0) as split_charge_txns,
        coalesce(c.split_charge_volume_usd, 0) as split_charge_volume_usd
    from charge_daily c
    full outer join session_daily s on c.block_date = s.block_date and c.token_address = s.token_address
),

{{ mpp_qualified_participants(dimension_columns=['token_address'], include_buyers=true, filter_fraud_flag=true) }}

select
    combined.block_date,
    combined.token_address,
    combined.charge_txns,
    combined.charge_volume_usd,
    combined.split_charge_txns,
    combined.split_charge_volume_usd,
    combined.session_txns,
    combined.session_volume_usd,
    combined.total_txns,
    combined.total_volume_usd,
    combined.total_real_txns,
    combined.total_gamed_txns,
    combined.total_real_volume_usd,
    combined.total_gamed_volume_usd,
    coalesce(qs.qualified_sellers, 0) as qualified_sellers,
    coalesce(qb.qualified_buyers, 0) as qualified_buyers,
    coalesce(nqs.new_qualified_sellers, 0) as new_qualified_sellers,
    coalesce(nqb.new_qualified_buyers, 0) as new_qualified_buyers
from combined
left join mpp_daily_qualified_sellers qs on combined.block_date = qs.date and combined.token_address = qs.token_address
left join mpp_daily_qualified_buyers qb on combined.block_date = qb.date and combined.token_address = qb.token_address
left join mpp_new_qualified_sellers nqs on combined.block_date = nqs.date and combined.token_address = nqs.token_address
left join mpp_new_qualified_buyers nqb on combined.block_date = nqb.date and combined.token_address = nqb.token_address
