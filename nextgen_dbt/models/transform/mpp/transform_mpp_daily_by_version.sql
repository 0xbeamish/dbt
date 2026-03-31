{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_mpp_daily_by_version",
    materialized="incremental",
    unique_key=["block_date", "fraud_flag"],
    incremental_strategy="merge",
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    database="TRANSFORM",
    schema="MPP",
    group="mpp"
) }}

{# Daily aggregation of MPP activity by fraud_flag (Real vs Gamed) #}
{# Sellers only — buyers are excluded because buyer definition requires fraud_flag=0, #}
{# so they'd only appear in the "Real" version, making the split meaningless. #}
{# #}
{# Seller qualification is applied WITHIN each fraud_flag bucket (not globally filtered to fraud_flag=0). #}
{# This means a seller with ≥3 gamed txns + ≥2 unique gamed buyers qualifies as a "gamed seller." #}
{# This is intentional and matches x402's by_version behavior — it shows how many sellers are #}
{# active in each category, useful for fraud analysis. #}

with charge_agg as (
    select
        block_date,
        fraud_flag,
        count(*) as txns,
        coalesce(sum(amount_usd), 0) as volume_usd,
        count(case when is_split then 1 end) as split_charge_txns,
        coalesce(sum(case when is_split then amount_usd end), 0) as split_charge_volume_usd
    from {{ ref('transform_mpp_txns') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1, 2
),

session_agg as (
    select
        block_date,
        fraud_flag,
        count(case when event_type = 'settled' then 1 end) as txns,
        coalesce(sum(case when event_type = 'settled' then settled_amount_usd end), 0) as volume_usd,
        0 as split_charge_txns,
        0 as split_charge_volume_usd
    from {{ ref('transform_mpp_sessions') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1, 2
),

combined as (
    select
        coalesce(c.block_date, s.block_date) as block_date,
        coalesce(c.fraud_flag, s.fraud_flag) as fraud_flag,
        coalesce(c.txns, 0) + coalesce(s.txns, 0) as txns,
        coalesce(c.volume_usd, 0) + coalesce(s.volume_usd, 0) as volume_usd,
        coalesce(c.split_charge_txns, 0) as split_charge_txns,
        coalesce(c.split_charge_volume_usd, 0) as split_charge_volume_usd
    from charge_agg c
    full outer join session_agg s on c.block_date = s.block_date and c.fraud_flag = s.fraud_flag
),

{# Seller qualification per fraud_flag version: >2 txns/day + ≥2 unique buyers within that version. #}
{# filter_fraud_flag=false: groups by fraud_flag instead of filtering to fraud_flag=0. #}
{{ mpp_qualified_participants(dimension_columns=['fraud_flag'], include_buyers=false, filter_fraud_flag=false) }}

select
    combined.block_date,
    combined.fraud_flag,
    combined.txns,
    combined.volume_usd,
    combined.split_charge_txns,
    combined.split_charge_volume_usd,
    coalesce(qs.qualified_sellers, 0) as qualified_sellers,
    coalesce(nqs.new_qualified_sellers, 0) as new_qualified_sellers
from combined
left join mpp_daily_qualified_sellers qs on combined.block_date = qs.date and combined.fraud_flag = qs.fraud_flag
left join mpp_new_qualified_sellers nqs on combined.block_date = nqs.date and combined.fraud_flag = nqs.fraud_flag
