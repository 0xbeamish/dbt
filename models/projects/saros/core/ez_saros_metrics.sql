{{
    config(
        materialized="incremental",
        snowflake_warehouse="SAROS",
        database="SAROS",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with price_data as (
    {{ get_coingecko_metrics("saros-finance") }}
)
, saros_amm_fundamental_data as (
    select
        date
        , type
        , fees
        , tvl
        , volume
    from {{ ref('fact_saros_fundamental_metrics') }}
    where type = 'Saros AMM'
)
, saros_dlmm_fundamental_data as (
    select
        date
        , type
        , fees
        , tvl
        , volume
    from {{ ref('fact_saros_fundamental_metrics') }}
    where type = 'Saros DLMM'
)
, saros_fundamental_data as (
    select
        date
        , sum(fees) as fees
        , sum(tvl) as tvl
        , sum(volume) as volume
    from {{ ref('fact_saros_fundamental_metrics') }}
    group by date
)
, supply_data as (
    select
        date
        , max_supply_native
        , total_supply_native
        , outstanding_supply_native
        , circulating_supply_native
    from {{ ref('fact_saros_supply_data') }}
)
select 
    date

    -- Market Data
    , price
    , market_cap as mc
    , fdmc
    , token_volume

    -- Usage Data
    , saros_data.tvl as tvl
    , saros_data.volume as volume

    -- Financial Data
    , saros_data.fees as fees
    , coalesce(saros_dlmm_data.fees * 0.8, 0) + coalesce(saros_amm_data.fees, 0) as validator_fee_allocation

    -- Revenue Data
    , coalesce(saros_dlmm_data.fees * 0.2, 0) as passive_revenue
    , coalesce(saros_dlmm_data.fees * 0.8, 0) + coalesce(saros_amm_data.fees, 0) as active_revenue
    , saros_data.fees as revenue

    -- Supply Data
    , max_supply_native
    , total_supply_native
    , outstanding_supply_native
    , circulating_supply_native
    
     -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from price_data
left join saros_fundamental_data saros_data using (date)
left join saros_amm_fundamental_data saros_amm_data using (date)
left join saros_dlmm_fundamental_data saros_dlmm_data using (date)
left join supply_data using (date)
where true
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=2) }}
