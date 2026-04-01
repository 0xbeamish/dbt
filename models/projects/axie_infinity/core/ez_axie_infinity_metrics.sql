{{
    config(
        materialized="incremental",
        snowflake_warehouse="AXIE",
        database="RESULTS",
        schema="EZ_METRICS",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        full_refresh=var("full_refresh", false)
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with supply_data as (
    select
        date,
        outstanding_supply_native,
        circulating_supply_native,
        total_supply_native
    from {{ ref('fact_axie_supply_data') }}
),
revenue_data as (
    select
        date,
        sum(revenue) as revenue
    from {{ ref('fact_axie_treasury_revenue') }}
    group by 1
),
treasury_data as (
    SELECT
        date,
        sum(daily_balance) as treasury
    from {{ ref('fact_axie_treasury_balance') }}
    group by 1
),
price_data as (
    {{ get_coingecko_metrics('axie-infinity') }}
),
date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'supply_data',
            'revenue_data',
            'treasury_data',
            'price_data'
        ]
    ) }}
)
select
    date_spine.date,
    'axie_infinity' as artemis_id,

    -- Market Metrics
    price_data.price,
    price_data.market_cap,
    price_data.fdmc,
    price_data.token_volume,

    -- Financial Metrics
    revenue_data.revenue,
    revenue_data.revenue as passive_revenue,

    -- Treasury Metrics
    treasury_data.treasury,

    -- Supply Metrics
    supply_data.outstanding_supply_native as outstanding_supply_native,
    supply_data.circulating_supply_native as circulating_supply_native,
    supply_data.total_supply_native as total_supply_native,

    -- Other Metrics
    price_data.token_turnover_circulating,
    price_data.token_turnover_fdv,

    -- Timestamp
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join supply_data using (date)
left join revenue_data using (date)
left join treasury_data using (date)
left join price_data using (date)
WHERE true
    {{ ez_metrics_incremental("date_spine.date", backfill_date) }}
    and date_spine.date < to_date(sysdate())
