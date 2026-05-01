{{ config(
    materialized="table", 
    snowflake_warehouse='hyperliquid_strategies',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

with seed_data as (
    select
        date::date as report_date,
        convertible_debt,
        convertible_debt_shares,
        non_convertible_debt,
        warrants as eq_warrants,
        warrant_shares as eq_warrant_shares,
        num_of_shares,
        num_of_tokens as seed_num_of_tokens,
        latest_cash as seed_latest_cash,
        eq_token_acquisition_price,
        deferred_tax_liability,
        other_adjustments
    from {{ ref('purr_datadump') }}
)
{# Daily-updating metrics (HYPE token holdings, cash) come from the DAT scraper
   which lands daily into raw_dat_treasury. Static fields (debt, warrants, deferred
   tax, other adjustments) and num_of_shares stay in the seed.
   Seed values win on date conflicts — the seed is manually curated and its
   numbers are authoritative; landing fills only the gap after the last seed row. #}
, landing_data as (
    select
        date::date as report_date,
        num_of_tokens as landing_num_of_tokens,
        latest_cash as landing_latest_cash
    from {{ source('dlt_landing', 'raw_dat_treasury') }}
    where lower(ticker) = 'purr'
      and date::date > (select max(date::date) from {{ ref('purr_datadump') }})
    qualify row_number() over (partition by date::date order by scraped_at desc) = 1
)
, source_data as (
    select
        report_date,
        convertible_debt,
        convertible_debt_shares,
        non_convertible_debt,
        eq_warrants,
        eq_warrant_shares,
        num_of_shares,
        seed_num_of_tokens as num_of_tokens,
        seed_latest_cash as latest_cash,
        eq_token_acquisition_price,
        deferred_tax_liability,
        other_adjustments
    from seed_data
    union all
    select
        report_date,
        null::float as convertible_debt,
        null::float as convertible_debt_shares,
        null::float as non_convertible_debt,
        null::float as eq_warrants,
        null::float as eq_warrant_shares,
        null::float as num_of_shares,
        landing_num_of_tokens as num_of_tokens,
        landing_latest_cash as latest_cash,
        null::float as eq_token_acquisition_price,
        null::float as deferred_tax_liability,
        null::float as other_adjustments
    from landing_data
)
-- Historical prices under old ticker (sonn), up to day before rename (SONN → PURR on 2025-12-03)
, sonn_equity as (
    select
        date,
        price,
        volume,
        historical_volatility
    from ({{get_equity_data_with_latest('sonn')}})
    where date <= '2025-12-02' -- last day under SONN ticker
)
-- Prices under new ticker (purr), from rename date onward
, purr_equity as (
    -- Historical data (exclude today to avoid overlap with realtime row below)
    select
        date,
        adj_close as price,
        volume * adj_close as volume,
        0 as historical_volatility
    from {{ ref('fact_equities_price') }}
    where lower(ticker) = 'purr'
    and date >= '2025-12-03' -- first day under PURR ticker
    and date <= dateadd(day, -1, to_date(sysdate()))

    union all

    -- Today's realtime data
    select
        to_date(sysdate()) as date,
        adj_close as price,
        volume * adj_close as volume,
        0 as historical_volatility
    from {{ ref('fact_equities_realtime_price') }}
    where lower(ticker) = 'purr'
)
, share_price_volume as (
    select * from sonn_equity
    union all
    select * from purr_equity
)
, data_spine as (
    SELECT
        ds.date
    FROM {{ ref('dim_date_spine') }} ds
    WHERE ds.date >= (select min(report_date) from source_data)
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
        num_of_shares,
        num_of_tokens,
        latest_cash,
        eq_token_acquisition_price,
        deferred_tax_liability,
        other_adjustments
    from data_spine ds
    left join source_data sd on ds.date = sd.report_date
)
, token_price as ({{get_coingecko_price_with_current_day('hyperliquid')}})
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
            when latest_cash = 0 then 0
            else coalesce(latest_cash, lag(latest_cash) ignore nulls over (order by date))
        end as latest_cash,
        coalesce(share_price_volume.price, lag(share_price_volume.price) ignore nulls over (order by data_with_date_spine.date)) as share_price,
        coalesce(share_price_volume.volume, lag(share_price_volume.volume) ignore nulls over (order by data_with_date_spine.date)) as share_volume,
        coalesce(share_price_volume.historical_volatility, lag(share_price_volume.historical_volatility) ignore nulls over (order by data_with_date_spine.date)) as historical_volatility,
        token_price.price as token_price,
        case
            when eq_token_acquisition_price = 0 then 0
            else coalesce(eq_token_acquisition_price, lag(eq_token_acquisition_price) ignore nulls over (order by date))
        end as eq_token_acquisition_price,
        case
            when deferred_tax_liability = 0 then 0
            else coalesce(deferred_tax_liability, lag(deferred_tax_liability) ignore nulls over (order by date))
        end as deferred_tax_liability,
        case
            when other_adjustments = 0 then 0
            else coalesce(other_adjustments, lag(other_adjustments) ignore nulls over (order by date))
        end as other_adjustments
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
        latest_cash,
        share_price,
        share_volume,
        historical_volatility,
        token_price,
        eq_token_acquisition_price,
        deferred_tax_liability,
        other_adjustments,
        lag(num_of_tokens) over (order by date) as prev_num_of_tokens,
        num_of_tokens - coalesce(lag(num_of_tokens) over (order by date), 0) as tokens_purchased
    from forward_fill_data
)

select
    date
    , coalesce(num_of_shares, 0) * coalesce(share_price, 0) as eq_market_cap
    , coalesce(num_of_tokens, 0) * coalesce(token_price, 0) as eq_nav
    , coalesce(num_of_shares, 0) + coalesce(convertible_debt_shares, 0) + coalesce(eq_warrant_shares, 0) as eq_fully_diluted_shares
    , coalesce(eq_fully_diluted_shares, 0) * coalesce(share_price, 0) as eq_fully_diluted_market_cap
    , coalesce(convertible_debt, 0) as eq_convertible_debt
    , coalesce(convertible_debt_shares, 0) as eq_convertible_debt_shares
    , coalesce(non_convertible_debt, 0) as eq_non_convertible_debt
    , coalesce(eq_warrants, 0) as eq_warrants
    , coalesce(eq_warrant_shares, 0) as eq_warrant_shares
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
    , sum(coalesce(tokens_purchased * eq_token_acquisition_price, 0)) over (order by date rows between unbounded preceding and current row) as eq_total_cost_basis
    , coalesce(eq_total_cost_basis / nullif(num_of_tokens, 0), 0) as eq_avg_cost_basis
    , coalesce(eq_nav - eq_total_cost_basis, 0) as eq_unrealized_pnl
    , coalesce((eq_nav - eq_total_cost_basis) / nullif(eq_total_cost_basis, 0) * 100, 0) as eq_unrealized_pnl_pct
    , coalesce((coalesce(num_of_shares, 0) * coalesce(share_price, 0)) + coalesce(convertible_debt, 0) + coalesce(non_convertible_debt, 0) - coalesce(latest_cash, 0), 0) as eq_ev
    , coalesce(((coalesce(num_of_shares, 0) * coalesce(share_price, 0)) + coalesce(convertible_debt, 0) + coalesce(non_convertible_debt, 0) - coalesce(latest_cash, 0)) / nullif(eq_nav, 0), 0) as eq_ev_mNav
    , coalesce((coalesce(share_price, 0) * (coalesce(num_of_shares, 0) + coalesce(eq_warrant_shares, 0) + coalesce(convertible_debt_shares, 0)) + (coalesce(convertible_debt, 0) + coalesce(non_convertible_debt, 0) - coalesce(latest_cash, 0))) / nullif(eq_nav, 0), 0) as eq_fd_ev_mNav
    , coalesce(eq_market_cap / nullif(eq_nav, 0), 0) as eq_m_nav
    , coalesce(eq_fully_diluted_market_cap / nullif(eq_nav, 0), 0) as eq_fdm_nav
    , coalesce(eq_nav / nullif(eq_num_of_shares, 0), 0) as eq_nav_per_share
    -- adjusted NAV (matches hypestrat.xyz dashboard methodology)
    , coalesce(deferred_tax_liability, 0) as eq_deferred_tax_liability
    , coalesce(other_adjustments, 0) as eq_other_adjustments
    , coalesce(eq_nav, 0) + coalesce(latest_cash, 0) - coalesce(deferred_tax_liability, 0) + coalesce(other_adjustments, 0) as eq_adjusted_nav
    , coalesce(eq_adjusted_nav / nullif(eq_fully_diluted_shares, 0), 0) as eq_adjusted_nav_per_share
    , coalesce(eq_fully_diluted_market_cap / nullif(eq_adjusted_nav, 0), 0) as eq_adjusted_m_nav
from cost_basis_calc