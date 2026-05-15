{% macro build_dat_metrics(ticker, coingecko_id, use_intrinio_fallback=false) %}

    {%- set dlt_landing_tickers = ['sbet', 'bmnr', 'mara', 'sdev'] -%}

with source_data as (
{% if ticker | lower in dlt_landing_tickers %}
    select
        date::date as report_date,
        null::float as convertible_debt,
        convertible_debt_shares,
        null::float as non_convertible_debt,
        null::float as eq_warrants,
        null::float as eq_warrant_shares,
        diluted_num_of_shares as num_of_shares,
        num_of_tokens,
        latest_cash,
        {# diluted_num_of_shares from raw_dat_treasury is already fully-diluted
           (treasury-stock-method, includes options/RSUs/warrants). Re-adding
           options + RSUs as eq_equity_awards on top would double-count, so
           null it here. Surfaces 0 for SBET/BMNR/MARA (their options/RSUs
           are NULL upstream); fixes a latent ~7M overcount for SDEV. #}
        null::float as eq_equity_awards
    from {{ source('dlt_landing', 'raw_dat_treasury') }}
    where lower(ticker) = lower('{{ ticker }}')
    qualify row_number() over (partition by date::date order by scraped_at desc) = 1
{% else %}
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
    from {{ ref(ticker ~ '_datadump') }}
    {% endif %}
)
, share_price_volume as (
    {% if use_intrinio_fallback %}
        {{ get_intrinio_equity_data_with_latest(ticker) }}
    {% else %}
        {{ get_equity_data_with_latest(ticker) }}
    {% endif %}
)
, data_spine as (
    SELECT
        ds.date
    FROM {{ ref('dim_date_spine') }} ds
    WHERE ds.date >= (select min(report_date) from source_data) -- start from earliest data
    and ds.date <= to_date(sysdate())
    and dayofweek(ds.date) not in (0, 6)  -- Exclude Saturday (6) and Sunday (0)
)
,data_with_date_spine as (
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
, token_price as ({{ get_coingecko_price_with_current_day(coingecko_id) }})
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
    , coalesce(num_of_shares, 0) + coalesce(convertible_debt_shares, 0) + coalesce(eq_warrant_shares, 0) + coalesce(eq_equity_awards, 0) as eq_fully_diluted_shares
    , coalesce(eq_fully_diluted_shares, 0) * coalesce(share_price, 0) as eq_fully_diluted_market_cap
    , coalesce(convertible_debt, 0) as eq_convertible_debt
    , coalesce(convertible_debt_shares, 0) as eq_convertible_debt_shares
    , coalesce(non_convertible_debt, 0) as eq_non_convertible_debt
    , coalesce(eq_warrants, 0) as eq_warrants
    , coalesce(eq_warrant_shares, 0) as eq_warrant_shares
    , coalesce(eq_equity_awards, 0) as eq_equity_awards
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
    , coalesce((coalesce(share_price, 0) * (coalesce(num_of_shares, 0) + coalesce(eq_warrant_shares, 0) + coalesce(convertible_debt_shares, 0) + coalesce(eq_equity_awards, 0)) + (coalesce(convertible_debt, 0) + coalesce(non_convertible_debt, 0) - coalesce(latest_cash, 0))) / nullif(eq_nav, 0), 0) as eq_fd_ev_mNav
    , coalesce(eq_market_cap / nullif(eq_nav, 0), 0) as eq_m_nav
    , coalesce(eq_fully_diluted_market_cap / nullif(eq_nav, 0), 0) as eq_fdm_nav
    , coalesce(eq_nav / nullif(num_of_shares, 0), 0) as eq_nav_per_share
from cost_basis_calc
{% endmacro %}
