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
select
    date
    , symbol
    , perp_txns
    , perp_fees
    , perp_volume
    , open_interest
    , funding_rate
from hip3_metrics
