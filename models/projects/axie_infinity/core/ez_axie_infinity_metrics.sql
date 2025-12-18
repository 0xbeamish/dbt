{{
    config(
        materialized="incremental",
        snowflake_warehouse="AXIE",
        database="axie_infinity",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        tags=["ez_metrics"],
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
)
, revenue_data as (
    select
        date,
        sum(revenue) as revenue
    from {{ ref('fact_axie_treasury_revenue') }}
    group by 1
)
, treasury_data as (
    SELECT
        date,
        sum(daily_balance) as treasury
    from {{ ref('fact_axie_treasury_balance') }}
    group by 1
)
, price_data as (
    {{ get_coingecko_metrics('axie-infinity') }}
)
select
    pd.date,
    'axie_infinity' as artemis_id,

    -- Market Metrics
    pd.price,
    pd.market_cap,
    pd.fdmc,
    pd.token_volume,

    -- Financial Metrics
    rd.revenue,
    rd.revenue as passive_revenue,


    -- Treasury Metrics
    td.treasury,

    -- Supply Metrics
    sd.outstanding_supply_native as outstanding_supply_native,
    sd.circulating_supply_native as circulating_supply_native,
    sd.total_supply_native as total_supply_native,

    -- Other Metrics
    pd.token_turnover_circulating,
    pd.token_turnover_fdv,
    
    -- Timestamp
    sysdate() as created_on,
    sysdate() as modified_on
from price_data pd
left join supply_data sd using (date)
left join revenue_data rd using (date)
left join treasury_data td using (date)
WHERE true
    {{ ez_metrics_incremental("pd.date", backfill_date) }}
    and pd.date < to_date(sysdate())
