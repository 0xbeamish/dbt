{{ config(materialized="table", snowflake_warehouse='microstrategy_strk') }}

with source_data as (
    select
        date::date as report_date,
        strk
    from {{ ref('mstr_datadump') }}
)
, share_price_volume as (
    {{get_equity_data_with_latest('strk')}}
)
, data_spine as (
    SELECT
        ds.date
    FROM {{ ref('dim_date_spine') }} ds
    WHERE ds.date >= (select min(date) from share_price_volume)
    and ds.date <= to_date(sysdate())
)
, data_with_date_spine as (
    select 
        ds.date,
        strk
    from data_spine ds
    left join source_data sd on ds.date = sd.report_date
)
, forward_fill_data as (
    select
        date,
        lag(strk) ignore nulls over (order by date) as num_of_shares,
        lag(strk) ignore nulls over (order by date) as notional_value,
        share_price_volume.price as share_price,
        share_price_volume.volume as share_volume,
        share_price_volume.historical_volatility as historical_volatility
    from data_with_date_spine
    left join share_price_volume using (date)
)
select 
    date
    , notional_value
    , num_of_shares * share_price as market_cap
    , num_of_shares as num_of_shares
    , share_price as share_price
    , share_volume as share_volume
    , historical_volatility as historical_volatility
    , 8 / share_price as yield
from forward_fill_data
