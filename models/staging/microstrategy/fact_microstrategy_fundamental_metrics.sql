{{ config(materialized="table", snowflake_warehouse='microstrategy', tags=["dat_fundamental_metrics"]) }}

with 
realtime_bitcoin_kpi as (
    select 
       btc_holdings
       , date_trunc('day', data_timestamp) as date
    from {{ ref('fact_microstrategy_bitcoin_kpi_realtime') }}
)
, bitcoin_price as (    
    select date as date, shifted_token_price_usd as price
    from PC_DBT_DB.PROD.fact_coingecko_token_date_adjusted_gold
    where
        coingecko_id = 'bitcoin'
        and date < dateadd(day, -1, to_date(sysdate()))
    union
    select dateadd('day', -1, to_date(sysdate())) as date, token_current_price as price
    from PC_DBT_DB.PROD.fact_coingecko_token_realtime_data
    where token_id = 'bitcoin'
    union
    select to_date(sysdate()) as date, token_current_price as price
    from PC_DBT_DB.PROD.fact_coingecko_token_realtime_data
    where token_id = 'bitcoin'
)
, realtime_bitcoin_kpi_with_price as (
    select 
        date_trunc('day', realtime_bitcoin_kpi.date) as date
        , btc_holdings
        , price as bitcoin_price
        , btc_holdings * price as btc_nav
    from realtime_bitcoin_kpi
    left join bitcoin_price using (date)
)
, realtime_mstr_kpis as (
    select
        date_trunc('day', data_timestamp) as date
        , daily_volume * 1000000 as trading_volume
        , debt * 1000000 as debt
        , market_cap * 1000000 as market_cap
    from {{ ref('fact_microstrategy_kpi_realtime') }}
)
, current_kpis as (
    select
        date_trunc('day', realtime_bitcoin_kpi_with_price.date) as date
        , btc_holdings
        , btc_nav
        , trading_volume
        , debt
        , market_cap
        , debt / btc_nav as debt_by_btc_nav
        , market_cap / btc_nav  as m_nav
    from realtime_bitcoin_kpi_with_price
    left join realtime_mstr_kpis using(date)

)
, historical_kpis as (
    select
        date_trunc('day', timestamp) as date
        , btc_holdings
        , btc_nav
        , trading_volume
        , debt
        , market_cap
        , debt_by_btc_nav
        , m_nav
    from {{ source('PC_DBT_DB_PROD', 'FACT_MICROSTRATEGY_BACKFILL_DATA') }}
)
, date_spine as (
    select 
        date
    from {{ ref('dim_date_spine') }}
    WHERE
        date >= (select min(date) from historical_kpis) and date <= to_date(sysdate())
)
, mstr_data as (
    select
        coalesce(current_kpis.date, historical_kpis.date) as date
        , coalesce(historical_kpis.btc_holdings, current_kpis.btc_holdings) as num_of_tokens  -- Historical first
        , coalesce(historical_kpis.btc_nav, current_kpis.btc_nav) as btc_nav
        , coalesce(historical_kpis.trading_volume, current_kpis.trading_volume) as trading_volume
        , coalesce(historical_kpis.debt, current_kpis.debt) as debt
        , coalesce(historical_kpis.market_cap, current_kpis.market_cap) as market_cap
        , coalesce(historical_kpis.debt_by_btc_nav, current_kpis.debt_by_btc_nav) as debt_by_nav
        , coalesce(historical_kpis.m_nav, current_kpis.m_nav) as m_nav
    from current_kpis
    full outer join historical_kpis using(date)
)
, mstr_source_data as (
    select
        date
        , eq_market_cap
        , eq_nav
        , eq_fully_diluted_shares
        , eq_fully_diluted_market_cap
        , eq_convertible_debt
        , eq_convertible_debt_shares
        , eq_non_convertible_debt
        , eq_warrants
        , eq_warrant_shares
        , eq_equity_awards
        , eq_num_of_tokens
        , eq_num_of_shares
        , share_price
        , eq_token_price
        , eq_historical_volatility
        , eq_share_volume
        , eq_m_nav
        , eq_fdm_nav
        , eq_latest_cash
        , eq_ev
        , eq_ev_mNav
        , eq_fd_ev_mNav
        , eq_nav_per_share
        , eq_tokens_purchased
        , eq_total_cost_basis
        , eq_avg_cost_basis
        , eq_unrealized_pnl
        , eq_unrealized_pnl_pct
        , strk_shares_converted
    from {{ref('fact_mstr_fundamental_metrics')}}
)
SELECT
    ds.date
    , coalesce(
        mstr_source_data.eq_num_of_tokens,
        mstr_data.num_of_tokens,
        lag(coalesce(mstr_source_data.eq_num_of_tokens, mstr_data.num_of_tokens)) ignore nulls over (order by ds.date)
    ) as eq_num_of_tokens
    , coalesce(btc_nav, lag(btc_nav) ignore nulls over (order by ds.date)) as eq_btc_nav
    , coalesce(trading_volume, lag(trading_volume) ignore nulls over (order by ds.date)) as eq_trading_volume
    , coalesce(debt, lag(debt) ignore nulls over (order by ds.date)) as eq_debt
    , coalesce(market_cap, lag(market_cap) ignore nulls over (order by ds.date)) as eq_market_cap
    , coalesce(debt_by_nav, lag(debt_by_nav) ignore nulls over (order by ds.date)) as eq_debt_by_nav
    , coalesce(mstr_source_data.eq_m_nav, lag(mstr_source_data.eq_m_nav) ignore nulls over (order by ds.date)) as eq_m_nav
    , eq_fully_diluted_shares
    , eq_fully_diluted_market_cap
    , eq_convertible_debt
    , eq_convertible_debt_shares
    , eq_non_convertible_debt
    , eq_warrants
    , eq_warrant_shares
    , eq_equity_awards
    , eq_num_of_shares
    , eq_fdm_nav
    , eq_latest_cash
    , eq_ev
    , eq_ev_mNav
    , eq_fd_ev_mNav
    , eq_nav_per_share
    , eq_tokens_purchased
    , eq_total_cost_basis
    , eq_avg_cost_basis
    , eq_unrealized_pnl
    , eq_unrealized_pnl_pct
    , strk_shares_converted
FROM date_spine as ds
LEFT JOIN mstr_data using (date)
LEFT JOIN mstr_source_data using (date)
