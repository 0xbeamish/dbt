{{
    config(
        materialized="table",
        database="HIP3",
        snowflake_warehouse="HIP3",
        schema="core",
        alias="ez_metrics_by_symbol",
        tags=["ez_metrics"],
    )
}}

with hip3_metrics as (
    select
        date
        , case
            when base_asset_clean = 'XYZ100' then 'NASDAQ 100'
            when base_asset_clean = 'US500' then 'S&P 500'
            else base_asset_clean end as symbol
        , perp_txns
        , perp_dau
        , fees as perp_fees
        , volume as perp_volume
        , open_interest
        , funding_rate
    from {{ ref('fact_hyperliquid_hip3_metrics') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['hip3_metrics'], column_name='symbol') }}
)

select
    date_spine.date
    , date_spine.symbol
    , hip3_metrics.perp_txns
    , hip3_metrics.perp_fees
    , hip3_metrics.perp_volume
    , hip3_metrics.open_interest
    , hip3_metrics.funding_rate
from date_spine
left join hip3_metrics using (date, symbol)
