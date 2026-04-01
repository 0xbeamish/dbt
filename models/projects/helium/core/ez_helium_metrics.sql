{{
    config(
        materialized="incremental",
        snowflake_warehouse="HELIUM",
        database="helium",
        schema="core",
        alias="ez_metrics",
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

with
    date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between '2020-04-17' and to_date(sysdate())
    ),
    revenue_data as (
        select date, hnt_burned, revenue
        from {{ ref("fact_helium_revenue_silver") }}
    ),
    fees_data as(
        select date, fees
        from {{ ref("fact_helium_fees_silver") }}
    ),
    new_mobile_subscribers_data as (
        select date, new_subscribers
        from {{ ref("fact_helium_new_mobile_subscribers") }}
    ),
    new_hotspot_onboards_data as (
        select date, device_onboards
        from {{ ref("fact_helium_new_hotspot_onboards") }}
    ),
    mints_data as (
        select date, daily_hnt_mints
        from {{ ref("fact_helium_mints_and_burns") }}
    ),
    buyback_data as (
        select date, buybacks, buybacks_native
        from {{ ref("fact_helium_buybacks") }}
    ),
    daily_supply_data as (
        select * from {{ ref("fact_helium_daily_supply_data") }}
    )
    , hnt_supply_metrics as (
        select
            date,
            max_supply_native,
            total_supply_native,
            outstanding_supply_native,
            circulating_supply_native        
        from {{ ref("fact_helium_supply_metrics") }}
    )
    , price_data as ({{ get_coingecko_metrics("helium") }})

select
    date_spine.date
    , 'helium' AS artemis_id

    -- Standardized Metrics)

    -- Market Metrics
    , price_data.price
    , price_data.market_cap
    , price_data.fdmc
    , price_data.token_volume
    
    -- Usage Metrics
    , new_mobile_subscribers_data.new_subscribers
    , new_hotspot_onboards_data.device_onboards

    -- Fee Metrics
    , fees_data.fees
    , revenue_data.revenue as service_fee_allocation
    , coalesce(revenue_data.hnt_burned, 0) * coalesce(price_data.price, 0) as burned_fee_allocation
    , revenue_data.hnt_burned as burned_fee_allocation_native

    -- Financial Metrics
    , (coalesce(revenue_data.hnt_burned, 0) * coalesce(price_data.price, 0)) + coalesce(buyback_data.buybacks, 0) as passive_revenue
    , 0 as active_revenue
    , (coalesce(revenue_data.hnt_burned, 0) + coalesce(buyback_data.buybacks_native, 0)) as revenue_native
    , (coalesce(revenue_data.hnt_burned, 0) * coalesce(price_data.price, 0)) + coalesce(buyback_data.buybacks, 0) as revenue

    -- Supply Metrics
    , hnt_supply_metrics.max_supply_native
    , hnt_supply_metrics.total_supply_native
    , hnt_supply_metrics.outstanding_supply_native
    , hnt_supply_metrics.circulating_supply_native
    , mints_data.daily_hnt_mints as gross_emissions_native
    , mints_data.daily_hnt_mints * coalesce(price_data.price, 0) as gross_emissions

    -- Buyback Metrics
    , buyback_data.buybacks
    , buyback_data.buybacks_native
    
    -- Other Metrics
    , price_data.token_turnover_circulating
    , price_data.token_turnover_fdv

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join revenue_data using (date)
left join price_data using (date)
left join fees_data using (date)
left join new_mobile_subscribers_data using (date)
left join new_hotspot_onboards_data using (date)
left join mints_data using (date)
left join daily_supply_data using (date)
left join hnt_supply_metrics using (date)
left join buyback_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
order by 1 desc