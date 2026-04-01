{{
    config(
        materialized="incremental",
        snowflake_warehouse="KINETIQ",
        database="kinetiq",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", none) %}

with daily_metrics as (
    select
        event_date as date,
        khype_price,
        running_tvl_tokens_hype,
        running_tvl_usd_hype,
        daily_fee_tokens,
        daily_fee_usd
    from {{ ref('fact_kinetiq_daily_metrics') }}
),
earn_supply as (
    select
        event_date as date,
        sum(case when flow_type = 'mint' then flow_tokens else 0 end) as vk_hype_minted_tokens,
        sum(case when flow_type = 'burn' then flow_tokens else 0 end) as vk_hype_burned_tokens,
        sum(
            case
                when flow_type = 'mint' then flow_tokens
                when flow_type = 'burn' then -flow_tokens
                else 0
            end
        ) as vk_hype_net_tokens,
        max(running_supply_tokens) as vk_hype_running_tokens
    from {{ ref('fact_kinetiq_earn_tvl') }}
    group by 1
),
perp_metrics as (
    select
        date,
        max(perp_dau) as perp_dau,
        sum(perp_txns) as perp_txns,
        sum(perp_fees) as perp_fees,
        sum(perp_volume) as perp_volume,
        sum(open_interest) as open_interest
    from {{ ref('fact_kinetiq_markets_metrics') }}
    group by 1
),
market_metrics as (
    {{ get_coingecko_metrics('kinetiq') }}
),
date_bounds as (
    select
        min(date) as min_date,
        max(date) as max_date
    from daily_metrics
),
date_spine as (
    select
        ds.date
    from {{ ref('dim_date_spine') }} ds
    cross join date_bounds b
    where ds.date < to_date(sysdate())
      and (b.min_date is null or ds.date >= b.min_date)
      and (b.max_date is null or ds.date <= b.max_date)
)
select
    ds.date,
    'kinetiq' as artemis_id,

    -- Financial Metrics
    market_metrics.price as price,
    market_metrics.market_cap as market_cap,
    market_metrics.fdmc as fdmc,
    market_metrics.token_volume as token_volume,

    -- Core Metrics
    coalesce(dm.running_tvl_usd_hype, 0)
        + coalesce(es.vk_hype_running_tokens, 0) * coalesce(dm.khype_price, 0) as tvl,
    coalesce(dm.running_tvl_tokens_hype, 0) as tvl_native,
    coalesce(dm.running_tvl_usd_hype, 0)
        + coalesce(es.vk_hype_running_tokens, 0) * coalesce(dm.khype_price, 0) as lst_tvl,
    coalesce(ku.daily_active_users, 0) as dau,
    coalesce(kt.total_transactions, 0) as txs,
    coalesce(dm.daily_fee_usd, 0) + coalesce(pm.perp_fees, 0) * 0.5 as revenue,
    coalesce(ky.yield_usd, 0) as yield_generated,

    -- Perp Metrics
    pm.perp_dau,
    pm.perp_txns,
    pm.perp_fees,
    pm.perp_fees * 0.5 as perp_revenue,
    pm.perp_volume,
    pm.open_interest,

    -- Vault Metrics
    coalesce(es.vk_hype_running_tokens, 0) * coalesce(dm.khype_price, 0) as vault_tvl,

    -- Timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine ds
left join daily_metrics dm
    on ds.date = dm.date
left join earn_supply es
    on ds.date = es.date
left join perp_metrics pm
    on ds.date = pm.date
left join {{ ref('fact_kinetiq_khype_users') }} ku
    on ds.date = ku.event_date
left join {{ ref('fact_kinetiq_khype_transactions') }} kt
    on ds.date = kt.event_date
left join {{ ref('fact_kinetiq_yield') }} ky
    on ds.date = ky.event_date
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())