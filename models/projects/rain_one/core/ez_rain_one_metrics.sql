{{
    config(
        materialized="incremental",
        snowflake_warehouse="RAIN_ONE",
        database="RESULTS",
        schema="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with burns as (
    select
        date,
        burns_native
    from {{ ref("fact_rain_one_arbitrum_burns") }}
)

, price_data as (
    {{ get_coingecko_metrics("rain") }}
)

, date_spine as (
    {{ custom_date_spine(ctes_list=[
        'burns'
    ]) }}
)

select
    date_spine.date,
    'rain_one' as app,
    'Prediction Market' as category,

    -- Market metrics
    price_data.price,
    price_data.market_cap,
    price_data.fdmc,
    price_data.token_volume,
    price_data.token_turnover_circulating,
    price_data.token_turnover_fdv,

    -- Burns
    coalesce(burns.burns_native, 0) as burns_native,
    coalesce(burns.burns_native, 0) * coalesce(price_data.price, 0) as burns,

    -- Revenue = burns (buy-and-burn model)
    coalesce(burns.burns_native, 0) * coalesce(price_data.price, 0) as revenue,

    -- Timestamps
    sysdate() as created_on,
    sysdate() as modified_on

from date_spine
left join burns using (date)
left join price_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
