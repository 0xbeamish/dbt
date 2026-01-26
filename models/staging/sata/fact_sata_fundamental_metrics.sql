{{ config(materialized="table", snowflake_warehouse='sata', tags=["dat_fundamental_metrics"]) }}

with source_data as (
    select
        date::date as report_date,
        sata_average_price,
        sata_shares,
        sata_issued,
        sata_notional,
        atm_issurance
    from {{ ref('asst_preferred_datadump') }}
    where date::date <= to_date(sysdate())
    order by report_date desc
)
, share_price_volume as (
    {{get_equity_data_with_latest('sata')}}
)
, data_spine as (
    SELECT
        ds.date
    FROM {{ ref('dim_date_spine') }} ds
    WHERE ds.date >= (select min(report_date) from source_data)
    and ds.date <= to_date(sysdate())
    and dayofweek(ds.date) not in (0, 6)  -- Exclude Saturday (6) and Sunday (0)
)
, data_with_date_spine as (
    select 
        ds.date,
        sd.sata_average_price,
        sd.sata_shares,
        sd.sata_issued,
        sd.sata_notional,
        sd.atm_issurance
    from data_spine ds
    left join source_data sd on ds.date = sd.report_date
)
, forward_fill_data as (
    select
        date,
        coalesce(sata_average_price, lag(sata_average_price) ignore nulls over (order by date)) as average_price,
        coalesce(sata_shares, lag(sata_shares) ignore nulls over (order by date)) as num_of_shares,
        coalesce(sata_issued, lag(sata_issued) ignore nulls over (order by date)) as num_of_shares_issued,
        coalesce(sata_notional, lag(sata_notional) ignore nulls over (order by date)) as sata_notional,
        coalesce(atm_issurance, lag(atm_issurance) ignore nulls over (order by date)) as atm_issuance,
        share_price_volume.price as share_price,
        share_price_volume.volume as share_volume,
        share_price_volume.historical_volatility as historical_volatility
    from data_with_date_spine
    left join share_price_volume using (date)
)
select 
    date
    , num_of_shares * share_price as market_cap
    , sata_notional
    , num_of_shares
    , num_of_shares_issued
    , atm_issuance
    , share_price
    , share_volume
    , historical_volatility
    , 12 / share_price as yield
from forward_fill_data