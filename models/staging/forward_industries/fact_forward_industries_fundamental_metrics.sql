{{ config(
    materialized="table",
    snowflake_warehouse='FORWARD_INDUSTRIES',
    tags=["dat_fundamental_metrics"]
) }}

with source_data as (
    select
        date::date as report_date,
        convertible_debt,
        convertible_debt_shares,
        non_convertible_debt,
        warrants as eq_warrants,
        warrant_shares as eq_warrant_shares,
        num_of_shares,
        num_of_tokens,
        latest_cash,
        equity_awards as eq_equity_awards
    from {{ ref('ford_datadump') }}
)
-- Historical prices under old ticker (ford), up to day before rename (FORD → FWDI on 2025-11-17)
, ford_equity as (
    select date, price, volume, historical_volatility
    from ({{get_equity_data_with_latest('ford')}})
    where date <= '2025-11-16' -- last day under FORD ticker
)
-- Prices under new ticker (fwdi), from rename date onward
-- Note: fundamental data (seed) stays in ford_datadump.csv by convention
, fwdi_equity as (
    -- Historical data (exclude today to avoid overlap with realtime row below)
    select
        date,
        adj_close as price,
        volume * adj_close as volume,
        0 as historical_volatility
    from {{ ref('fact_equities_price') }}
    where lower(ticker) = 'fwdi'
    and date >= '2025-11-17' -- first day under FWDI ticker
    and date <= dateadd(day, -1, to_date(sysdate()))

    union all

    -- Today's realtime data
    select
        to_date(sysdate()) as date,
        adj_close as price,
        volume * adj_close as volume,
        0 as historical_volatility
    from {{ ref('fact_equities_realtime_price') }}
    where lower(ticker) = 'fwdi'
)
, share_price_volume as (
    select * from ford_equity
    union all
    select * from fwdi_equity
)
, data_spine as (
    select ds.date
    from {{ ref('dim_date_spine') }} ds
    where ds.date >= (select min(report_date) from source_data)
    and ds.date <= to_date(sysdate())
    and dayofweek(ds.date) not in (0, 6)
)
, data_with_date_spine as (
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
        latest_cash
    from data_spine ds
    left join source_data sd on ds.date = sd.report_date
)
, token_price as ({{get_coingecko_price_with_current_day('solana')}})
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
        coalesce(share_price_volume.price, lag(share_price_volume.price) ignore nulls over (order by data_with_date_spine.date)) as share_price,
        coalesce(share_price_volume.volume, lag(share_price_volume.volume) ignore nulls over (order by data_with_date_spine.date)) as share_volume,
        coalesce(share_price_volume.historical_volatility, lag(share_price_volume.historical_volatility) ignore nulls over (order by data_with_date_spine.date)) as historical_volatility,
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
    , coalesce(num_of_shares, 0) * coalesce(share_price, 0) as market_cap
    , coalesce(num_of_tokens, 0) * coalesce(token_price, 0) as nav
    , coalesce(num_of_shares, 0) + coalesce(convertible_debt_shares, 0) + coalesce(eq_warrant_shares, 0) + coalesce(eq_equity_awards, 0) as fully_diluted_shares
    , coalesce(fully_diluted_shares, 0) * coalesce(share_price, 0) as fully_diluted_market_cap
    , coalesce(convertible_debt, 0) as convertible_debt
    , coalesce(convertible_debt_shares, 0) as convertible_debt_shares
    , coalesce(non_convertible_debt, 0) as non_convertible_debt
    , coalesce(eq_warrants, 0) as eq_warrants
    , coalesce(eq_warrant_shares, 0) as eq_warrant_shares
    , coalesce(eq_equity_awards, 0) as eq_equity_awards
    , coalesce(num_of_tokens, 0) as num_of_tokens
    , coalesce(num_of_shares, 0) as num_of_shares
    , coalesce(share_price, 0) as share_price
    , coalesce(token_price, 0) as token_price
    , coalesce(historical_volatility, 0) as historical_volatility
    , coalesce(share_volume, 0) as share_volume
    , coalesce(latest_cash, 0) as latest_cash
    -- Token activity metrics
    , coalesce(tokens_purchased, 0) as eq_tokens_purchased
    -- Cost basis and PNL metrics
    , sum(coalesce(tokens_purchased * token_price, 0)) over (order by date rows between unbounded preceding and current row) as eq_total_cost_basis
    , coalesce(eq_total_cost_basis / nullif(num_of_tokens, 0), 0) as eq_avg_cost_basis
    , coalesce(nav - eq_total_cost_basis, 0) as eq_unrealized_pnl
    , coalesce((nav - eq_total_cost_basis) / nullif(eq_total_cost_basis, 0) * 100, 0) as eq_unrealized_pnl_pct
    -- Equity Valuation Metrics
    , coalesce((coalesce(num_of_shares, 0) * coalesce(share_price, 0)) + coalesce(convertible_debt, 0) + coalesce(non_convertible_debt, 0) - coalesce(latest_cash, 0), 0) as eq_ev
    , coalesce(((coalesce(num_of_shares, 0) * coalesce(share_price, 0)) + coalesce(convertible_debt, 0) + coalesce(non_convertible_debt, 0) - coalesce(latest_cash, 0)) / nullif(nav, 0), 0) as eq_ev_mNav
    , coalesce((coalesce(share_price, 0) * (coalesce(num_of_shares, 0) + coalesce(eq_warrant_shares, 0) + coalesce(convertible_debt_shares, 0) + coalesce(eq_equity_awards, 0)) + (coalesce(convertible_debt, 0) + coalesce(non_convertible_debt, 0) - coalesce(latest_cash, 0))) / nullif(nav, 0), 0) as eq_fd_ev_mNav
    , coalesce(market_cap / nullif(nav, 0), 0) as m_nav
    , coalesce(fully_diluted_market_cap / nullif(nav, 0), 0) as fdm_nav
    , coalesce(nav / nullif(num_of_shares, 0), 0) as nav_per_share
from cost_basis_calc
