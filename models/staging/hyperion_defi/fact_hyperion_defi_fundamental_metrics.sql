{{ config(materialized="table") }}

with source_data as (
    select
        date::date as report_date,
        num_of_shares,
        num_of_tokens,
        cash,
        debt
    from {{ ref('hyperion_defi_datadump') }}
), data_spine as (
    SELECT
        ds.date
    FROM {{ ref('dim_date_spine') }} ds
    WHERE ds.date >= (select min(report_date) from source_data)
    and ds.date <= to_date(sysdate())
),
data_with_date_spine as (
    select 
        ds.date,
        sd.num_of_shares,
        sd.num_of_tokens as num_of_tokens,
        sd.cash as cash,
        sd.debt as debt
    from data_spine ds
    left join source_data sd on ds.date = sd.report_date
)
, hypd_price_volume as (
    {{get_equity_data_with_latest('HYPD')}}
)
, hype_price as ({{get_coingecko_price_with_current_day('hyperliquid')}})
, forward_fill_data as (
    select
        date,
        lag(num_of_shares) ignore nulls over (order by date) as num_of_shares,
        lag(num_of_tokens) ignore nulls over (order by date) as num_of_tokens,
        lag(cash) ignore nulls over (order by date) as cash,
        lag(debt) ignore nulls over (order by date) as debt,
        hypd_price_volume.price as share_price,
        hypd_price_volume.volume as share_volume,
        hypd_price_volume.historical_volatility as historical_volatility,
        hype_price.price as token_price
    from data_with_date_spine
    left join hypd_price_volume using (date)
    left join hype_price using (date)
)
select
    date
    , num_of_shares * share_price as market_cap
    , num_of_tokens * token_price as nav
    , num_of_tokens
    , num_of_shares
    , share_price
    , token_price
    , share_volume
    , historical_volatility
    , cash
    , coalesce(debt, 0) as debt
    , market_cap + coalesce(debt, 0) - cash as enterprise_value
    , market_cap / nav as m_nav
from forward_fill_data
