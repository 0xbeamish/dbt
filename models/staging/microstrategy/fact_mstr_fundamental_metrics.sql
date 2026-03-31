{{ config(materialized="table", snowflake_warehouse='microstrategy', tags=["dat_fundamental_metrics"], group="dat_fundamental_metrics") }}

with datadump_data as (
    select
        date::date as report_date,
        convertible_debt,
        convertible_debt_shares as datadump_convertible_debt_shares,
        non_convertible_debt,
        warrants as eq_warrants,
        warrant_shares as eq_warrant_shares,
        equity_awards as datadump_equity_awards,
        num_of_shares,
        num_of_tokens as datadump_tokens,
        latest_cash as datadump_cash,
        strk_shares_converted as datadump_strk_shares_converted
    from {{ ref('mstr_datadump') }}
)
, scraper_data as (
    select
        date::date as report_date,
        num_of_tokens,
        latest_cash,
        strk_convert_shares,
        convertible_debt_shares,
        options_outstanding + rsu_psu_unvested as equity_awards
    from {{ source('dlt_landing', 'raw_dat_treasury') }}
    where lower(ticker) = lower('MSTR')
      and num_of_tokens is not null
      and num_of_tokens > 0
    qualify row_number() over (partition by date::date order by scraped_at desc) = 1
)
, source_data as (
    select
        coalesce(d.report_date, s.report_date) as report_date,
        d.convertible_debt,
        coalesce(s.convertible_debt_shares, d.datadump_convertible_debt_shares) as convertible_debt_shares,
        d.non_convertible_debt,
        d.eq_warrants,
        d.eq_warrant_shares,
        coalesce(s.equity_awards, d.datadump_equity_awards) as eq_equity_awards,
        d.num_of_shares,
        coalesce(s.num_of_tokens, d.datadump_tokens) as num_of_tokens,
        coalesce(s.latest_cash, d.datadump_cash) as latest_cash,
        coalesce(s.strk_convert_shares, d.datadump_strk_shares_converted) as strk_shares_converted
    from datadump_data d
    full outer join scraper_data s on d.report_date = s.report_date
)
, share_price_volume as (
    {{get_equity_data_with_latest('MSTR')}}
)
, data_spine as (
    SELECT
        ds.date
    FROM {{ ref('dim_date_spine') }} ds
    WHERE ds.date >= (select min(report_date) from source_data) -- start from earliest data
    and ds.date <= to_date(sysdate())
    and dayofweek(ds.date) not in (0, 6) 
),
data_with_date_spine as (
    select
        ds.date,
        convertible_debt,
        convertible_debt_shares,
        non_convertible_debt,
        eq_warrants,
        eq_warrant_shares,
        eq_equity_awards,
        num_of_shares,
        num_of_tokens,
        latest_cash,
        strk_shares_converted
    from data_spine ds
    left join source_data sd on ds.date = sd.report_date
)
, token_price as ({{get_coingecko_price_with_current_day('bitcoin')}})
, forward_fill_data as (
    select
        date,
        case 
            when num_of_shares = 0 then 0
            else coalesce(num_of_shares, lag(num_of_shares) ignore nulls over (order by date)) 
        end as num_of_shares,
        case 
            when num_of_tokens = 0 then 0
            else coalesce(num_of_tokens, lag(num_of_tokens) ignore nulls over (order by date)) 
        end as num_of_tokens,
        case 
            when convertible_debt = 0 then 0
            else coalesce(convertible_debt, lag(convertible_debt) ignore nulls over (order by date)) 
        end as convertible_debt,
        case 
            when convertible_debt_shares = 0 then 0
            else coalesce(convertible_debt_shares, lag(convertible_debt_shares) ignore nulls over (order by date)) 
        end as convertible_debt_shares,
        case 
            when non_convertible_debt = 0 then 0
            else coalesce(non_convertible_debt, lag(non_convertible_debt) ignore nulls over (order by date)) 
        end as non_convertible_debt,
        case 
            when eq_warrants = 0 then 0
            else coalesce(eq_warrants, lag(eq_warrants) ignore nulls over (order by date)) 
        end as eq_warrants,
        case
            when eq_warrant_shares = 0 then 0
            else coalesce(eq_warrant_shares, lag(eq_warrant_shares) ignore nulls over (order by date))
        end as eq_warrant_shares,
        case
            when eq_equity_awards = 0 then 0
            else coalesce(eq_equity_awards, lag(eq_equity_awards) ignore nulls over (order by date))
        end as eq_equity_awards,
        case
            when latest_cash = 0 then 0
            else coalesce(latest_cash, lag(latest_cash) ignore nulls over (order by date))
        end as latest_cash,
        case
            when strk_shares_converted = 0 then 0
            else coalesce(strk_shares_converted, lag(strk_shares_converted) ignore nulls over (order by date))
        end as strk_shares_converted,
        share_price_volume.price as share_price,
        share_price_volume.volume as share_volume,
        share_price_volume.historical_volatility as historical_volatility,
        token_price.price as token_price
    from data_with_date_spine
    left join share_price_volume using (date)
    left join token_price using (date)
)
, cost_basis_calc as (
    select
        date,
        num_of_shares,
        num_of_tokens,
        convertible_debt,
        convertible_debt_shares,
        non_convertible_debt,
        eq_warrants,
        eq_warrant_shares,
        eq_equity_awards,
        latest_cash,
        strk_shares_converted,
        share_price,
        share_volume,
        historical_volatility,
        token_price,
        lag(num_of_tokens) over (order by date) as prev_num_of_tokens,
        num_of_tokens - coalesce(lag(num_of_tokens) over (order by date), 0) as tokens_purchased
    from forward_fill_data
)

select
    date
    , coalesce(num_of_shares, 0) * coalesce(share_price, 0) as eq_market_cap
    , coalesce(num_of_tokens, 0) * coalesce(token_price, 0) as eq_nav
    , coalesce(num_of_shares, 0) + coalesce(convertible_debt_shares, 0) + coalesce(eq_warrant_shares, 0) + coalesce(eq_equity_awards, 0) + coalesce(strk_shares_converted, 0) as eq_fully_diluted_shares
    , coalesce(eq_fully_diluted_shares, 0) * coalesce(share_price, 0) as eq_fully_diluted_market_cap
    , coalesce(convertible_debt, 0) as eq_convertible_debt
    , coalesce(convertible_debt_shares, 0) as eq_convertible_debt_shares
    , coalesce(non_convertible_debt, 0) as eq_non_convertible_debt
    , coalesce(eq_warrants, 0) as eq_warrants
    , coalesce(eq_warrant_shares, 0) as eq_warrant_shares
    , coalesce(eq_equity_awards, 0) as eq_equity_awards
    , coalesce(strk_shares_converted, 0) as strk_shares_converted
    , coalesce(num_of_tokens, 0) as eq_num_of_tokens
    , coalesce(num_of_shares, 0) as eq_num_of_shares
    , coalesce(share_price, 0) as share_price
    , coalesce(token_price, 0) as eq_token_price
    , coalesce(historical_volatility, 0) as eq_historical_volatility
    , coalesce(share_volume, 0) as eq_share_volume
    , coalesce(latest_cash, 0) as eq_latest_cash
    -- Token activity metrics
    , coalesce(tokens_purchased, 0) as eq_tokens_purchased
    -- Cost basis and PNL metrics
    , sum(coalesce(tokens_purchased * token_price, 0)) over (order by date rows between unbounded preceding and current row) as eq_total_cost_basis
    , coalesce(eq_total_cost_basis / nullif(num_of_tokens, 0), 0) as eq_avg_cost_basis
    , coalesce(eq_nav - eq_total_cost_basis, 0) as eq_unrealized_pnl
    , coalesce((eq_nav - eq_total_cost_basis) / nullif(eq_total_cost_basis, 0) * 100, 0) as eq_unrealized_pnl_pct
    -- Equity Valuation Metrics
    , coalesce((coalesce(num_of_shares, 0) * coalesce(share_price, 0)) + coalesce(convertible_debt, 0) + coalesce(non_convertible_debt, 0) - coalesce(latest_cash, 0), 0) as eq_ev
    , coalesce(((coalesce(num_of_shares, 0) * coalesce(share_price, 0)) + coalesce(convertible_debt, 0) + coalesce(non_convertible_debt, 0) - coalesce(latest_cash, 0)) / nullif(eq_nav, 0), 0) as eq_ev_mNav
    , coalesce((coalesce(share_price, 0) * (coalesce(num_of_shares, 0) + coalesce(eq_warrant_shares, 0) + coalesce(convertible_debt_shares, 0) + coalesce(eq_equity_awards, 0) + coalesce(strk_shares_converted, 0)) + (coalesce(convertible_debt, 0) + coalesce(non_convertible_debt, 0) - coalesce(latest_cash, 0))) / nullif(eq_nav, 0), 0) as eq_fd_ev_mNav
    , coalesce(eq_nav / nullif(eq_fully_diluted_shares, 0), 0) as eq_nav_per_share
    , coalesce(eq_market_cap / nullif(eq_nav, 0), 0) as eq_m_nav
    , coalesce(eq_fully_diluted_market_cap / nullif(eq_nav, 0), 0) as eq_fdm_nav
from cost_basis_calc
