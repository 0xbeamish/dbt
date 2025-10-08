{% macro build_dat_metrics(ticker, coingecko_id) %}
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
    from {{ ref(ticker ~ '_datadump') }}
)
, share_price_volume as (
    {{get_equity_data_with_latest(ticker)}}
)
, data_spine as (
    SELECT
        ds.date
    FROM {{ ref('dim_date_spine') }} ds
    WHERE ds.date >= (select min(date) from share_price_volume)
    and ds.date <= to_date(sysdate())
)
,data_with_date_spine as (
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
, token_price as ({{get_coingecko_price_with_current_day(coingecko_id)}})
, forward_fill_data as (
    select
        date,
        coalesce(num_of_shares, lag(num_of_shares) ignore nulls over (order by date)) as num_of_shares,
        coalesce(num_of_tokens, lag(num_of_tokens) ignore nulls over (order by date)) as num_of_tokens,
        coalesce(convertible_debt, lag(convertible_debt) ignore nulls over (order by date)) as convertible_debt,
        coalesce(convertible_debt_shares, lag(convertible_debt_shares) ignore nulls over (order by date)) as convertible_debt_shares,
        coalesce(non_convertible_debt, lag(non_convertible_debt) ignore nulls over (order by date)) as non_convertible_debt,
        coalesce(warrents, lag(warrents) ignore nulls over (order by date)) as warrents,
        coalesce(warrent_shares, lag(warrent_shares) ignore nulls over (order by date)) as warrent_shares,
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
{% endmacro %}