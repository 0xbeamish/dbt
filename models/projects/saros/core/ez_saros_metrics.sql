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
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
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
    qualify row_number() over (partition by date order by date desc) = 1 -- needed to dedupe because it was causing issues when running the model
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
    qualify row_number() over (partition by date order by date desc) = 1 -- needed to dedupe because it was causing issues when running the model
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
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'saros_amm_fundamental_data',
            'saros_dlmm_fundamental_data',
            'saros_fundamental_data',
            'supply_data',
            'price_data'
        ]
    ) }}
)
select
    date_spine.date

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
from date_spine
left join price_data using (date)
left join saros_fundamental_data saros_data using (date)
left join saros_amm_fundamental_data saros_amm_data using (date)
left join saros_dlmm_fundamental_data saros_dlmm_data using (date)
left join supply_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date, custom_healing_days=2) }}
and date_spine.date < to_date(sysdate())
