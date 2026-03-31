{{ config(materialized="table", snowflake_warehouse='strf', tags=["dat_fundamental_metrics"], group="dat_fundamental_metrics") }}

with source_data as (
    select
        date::date as report_date,
        strf
    from {{ ref('mstr_datadump') }}
)
, share_data as (
    select
        date::date as report_date,
        strf_shares,
        strf_issued
    from {{ ref('mstr_preferred_datadump') }}
    where date::date <= to_date(sysdate())
    order by report_date desc
)
, share_price_volume as (
    {# Intrinio bridge: GOLD_EQUITIES (Massive) lacks volume history for STRF. #}
    {# TODO: switch back to get_equity_data_with_latest once Massive has coverage. #}
    {{get_intrinio_equity_data_with_latest('strf')}}
)
, data_spine as (
    SELECT
        ds.date
    FROM {{ ref('dim_date_spine') }} ds
    WHERE ds.date >= (select min(report_date) from share_data)
    and ds.date <= to_date(sysdate())
    and dayofweek(ds.date) not in (0, 6)  -- Exclude Saturday (6) and Sunday (0)
)
, data_with_date_spine as (
    select 
        ds.date,
        strf,
        sh.strf_shares,
        sh.strf_issued
    from data_spine ds
    left join source_data sd on ds.date = sd.report_date
    left join share_data sh on ds.date = sh.report_date
)
, forward_fill_data as (
    select
        date,
        coalesce(strf, lag(strf) ignore nulls over (order by date)) as notional_value,
        coalesce(strf_shares, lag(strf_shares) ignore nulls over (order by date)) as num_of_shares,
        coalesce(strf_issued, lag(strf_issued) ignore nulls over (order by date)) as num_of_shares_issued,  -- ← FIXED
        share_price_volume.price as share_price,
        share_price_volume.volume as share_volume,
        share_price_volume.historical_volatility as historical_volatility
    from data_with_date_spine
    left join share_price_volume using (date)
)
select
    date
    , notional_value as eq_notional_value
    , num_of_shares * share_price as eq_market_cap
    , num_of_shares as eq_num_of_shares
    , num_of_shares_issued as eq_num_of_shares_issued
    , share_price as share_price
    , share_volume as eq_share_volume
    , historical_volatility as eq_historical_volatility
    , 10 / share_price as eq_yield
from forward_fill_data