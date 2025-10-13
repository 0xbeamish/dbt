{{ config(materialized="table", snowflake_warehouse='metaplanet', tags=["dat_fundamental_metrics"]) }}

with source_data as (
    select
        date::date as report_date,
        convertible_debt,
        convertible_debt_shares,
        non_convertible_debt,
        warrents,
        warrent_shares,
        num_of_shares,
        num_of_tokens
    from {{ ref('mtplf_datadump_v2') }}
)
, mtplf_share_price_volume as (
    {{ get_equity_yfinance_data_with_latest('MTPLF') }}
)
, old_share_price_volume as (
    {{ get_equity_yfinance_data_with_latest('3350.T') }}
)
, jpusdx_share_price_volume as (
    {{ get_equity_yfinance_data_with_latest('JPYUSD=X') }}
)
, share_price_volume as (
    select
        coalesce(m.date, s.date) as date,
        coalesce(m.price, s.price * j.price) as price,
        coalesce(m.volume, s.volume) as volume,
        coalesce(m.historical_volatility, s.historical_volatility) as historical_volatility
    from mtplf_share_price_volume m
    full join old_share_price_volume s using (date)
    left join jpusdx_share_price_volume j on s.date = j.date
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
        convertible_debt,
        convertible_debt_shares,
        non_convertible_debt,
        warrents,
        warrent_shares,
        num_of_shares,
        num_of_tokens
    from data_spine ds
    left join source_data sd on ds.date = sd.report_date
)
, token_price as ({{get_coingecko_price_with_current_day('bitcoin')}})
, forward_fill_data as (
    select
        date,
        lag(num_of_shares) ignore nulls over (order by date) as num_of_shares,
        lag(num_of_tokens) ignore nulls over (order by date) as num_of_tokens,
        lag(convertible_debt) ignore nulls over (order by date) as convertible_debt,
        lag(convertible_debt_shares) ignore nulls over (order by date) as convertible_debt_shares,
        lag(non_convertible_debt) ignore nulls over (order by date) as non_convertible_debt,
        lag(warrents) ignore nulls over (order by date) as warrents,
        lag(warrent_shares) ignore nulls over (order by date) as warrent_shares,
        share_price_volume.price as share_price,
        share_price_volume.volume as share_volume,
        share_price_volume.historical_volatility as historical_volatility,
        token_price.price as token_price
    from data_with_date_spine
    left join share_price_volume using (date)
    left join token_price using (date)
)
select
    date
    , num_of_shares * share_price as market_cap
    , num_of_tokens * token_price as nav
    , num_of_shares + coalesce(convertible_debt_shares, 0) + coalesce(warrent_shares, 0) as fully_diluted_shares
    , fully_diluted_shares * share_price as fully_diluted_market_cap
    , convertible_debt
    , convertible_debt_shares
    , non_convertible_debt
    , warrents
    , warrent_shares
    , num_of_tokens
    , num_of_shares
    , share_price
    , token_price
    , historical_volatility
    , share_volume
    , market_cap / nav as m_nav
    , fully_diluted_market_cap / nav as fdm_nav
from forward_fill_data
