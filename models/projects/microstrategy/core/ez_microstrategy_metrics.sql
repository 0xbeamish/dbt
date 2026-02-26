{{
    config(
        materialized="incremental",
        snowflake_warehouse="MICROSTRATEGY",
        database="microstrategy",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["dat_ez_metrics", "ai_agent_enabled"],
    )
}}

{% set backfill_date = var("backfill_date", none) %}

with
mstr_price as ({{get_equity_data_with_latest('MSTR')}})
, strf_data as (
    select date, notional_value as strf_notional
    from {{ ref('fact_strf_fundamental_metrics') }}
)
, strk_data as (
    select date, notional_value as strk_notional
    from {{ ref('fact_strk_fundamental_metrics') }}
)
, strc_data as (
    select date, notional_value as strc_notional
    from {{ ref('fact_strc_fundamental_metrics') }}
)
, strd_data as (
    select date, notional_value as strd_notional
    from {{ ref('fact_strd_fundamental_metrics') }}
)
select
    date
    , mstr_price.price
    , num_of_tokens
    , btc_nav as nav
    , trading_volume as share_volume
    , debt
    , eq_ev
    , market_cap as mc
    , debt_by_nav
    , m_nav
    , mstr_price.historical_volatility as historical_volatility
    , fully_diluted_market_cap
    , fully_diluted_shares
    , convertible_debt
    , convertible_debt_shares
    , coalesce(non_convertible_debt, 0) as non_convertible_debt
    , coalesce(eq_warrants, 0) as eq_warrants
    , coalesce(eq_warrant_shares, 0) as eq_warrant_shares
    , coalesce(eq_equity_awards, 0) as eq_equity_awards
    , coalesce(strk_shares_converted, 0) as strk_shares_converted
    , num_of_shares
    , fdm_nav
    , coalesce(num_of_tokens / nullif(num_of_shares, 0), 0) as token_per_share
    , coalesce(latest_cash, 0) as latest_cash
    , eq_ev_mNav
    , eq_fd_ev_mNav
    , nav_per_share
    -- cost basis and PNL metrics (from fact table)
    , eq_tokens_purchased
    , eq_total_cost_basis
    , eq_avg_cost_basis
    , eq_unrealized_pnl
    , eq_unrealized_pnl_pct
    -- MSTR instrument metrics
    , coalesce(strf_notional, 0) + coalesce(strk_notional, 0) + coalesce(strc_notional, 0) + coalesce(strd_notional, 0) as total_preferred_notional
    , coalesce((coalesce(non_convertible_debt, 0) + coalesce(convertible_debt, 0)) / nullif(btc_nav, 0) * 100, 0) as eq_leverage_ratio
    , coalesce((coalesce(non_convertible_debt, 0) + coalesce(convertible_debt, 0) + coalesce(strf_notional, 0) + coalesce(strk_notional, 0) + coalesce(strc_notional, 0) + coalesce(strd_notional, 0)) / nullif(btc_nav, 0) * 100, 0) as eq_amplification_ratio
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from {{ ref('fact_microstrategy_fundamental_metrics') }}
left join mstr_price using(date)
left join strf_data using(date)
left join strk_data using(date)
left join strc_data using(date)
left join strd_data using(date)
where true
    and dayofweek(date) not in (0, 6)  -- Exclude Saturday (6) and Sunday (0)
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=2) }}
