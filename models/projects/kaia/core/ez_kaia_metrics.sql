{{
    config(
        materialized="incremental",
        snowflake_warehouse="KAIA",
        database="kaia",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with 
    kaia_dex_volumes as (
        select date, daily_volume as dex_volumes
        from {{ ref("fact_kaia_daily_dex_volumes") }}
    ), 
    fees_data as (
        select date, fees_native, base_fee_native
        from {{ ref("fact_kaia_fees") }}
    ),
    supply_data as (
        select date, total_supply_native, outstanding_supply_native, circulating_supply_native
        from {{ ref("fact_kaia_supply_data") }}
    ),
    price_data as ({{ get_coingecko_metrics("kaia") }}),
    date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between '2022-08-01' and to_date(sysdate())
    )
select
    date_spine.date 
    , 'kaia' as artemis_id

    -- Standardized Metrics
    -- Market Data Metrics
    , price
    , market_cap
    , fdmc

    -- Fee Metrics
    , fees_data.fees_native * price as fees
    , fees_data.base_fee_native * price as burned_fee_allocation

    , fees_data.fees_native * price as revenue
    , (fees_data.fees_native - fees_data.base_fee_native) * 0.5 * price + fees_data.base_fee_native * price as passive_revenue
    , (fees_data.fees_native - fees_data.base_fee_native) * 0.5 * price as active_revenue

    -- Supply Metrics
    , supply_data.total_supply_native as total_supply_native
    , supply_data.outstanding_supply_native as outstanding_supply_native
    , supply_data.circulating_supply_native as circulating_supply_native

    -- Chain Metrics
    , kaia_dex_volumes.dex_volumes AS chain_spot_volume
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join kaia_dex_volumes using (date)
left join price_data using (date)
left join fees_data using (date)
left join supply_data using (date)
where true
{{ ez_metrics_incremental('date', backfill_date) }}
and date < to_date(sysdate())