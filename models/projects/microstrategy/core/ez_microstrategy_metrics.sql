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
        group="dat_ez_metrics",
        tags=["dat_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", none) %}

with
strf_data as (
    select date, eq_notional_value as strf_notional
    from {{ ref('fact_strf_fundamental_metrics') }}
)
, strk_data as (
    select date, eq_notional_value as strk_notional
    from {{ ref('fact_strk_fundamental_metrics') }}
)
, strc_data as (
    select date, eq_notional_value as strc_notional
    from {{ ref('fact_strc_fundamental_metrics') }}
)
, strd_data as (
    select date, eq_notional_value as strd_notional
    from {{ ref('fact_strd_fundamental_metrics') }}
)
select
    date
    , share_price
    , share_price as price
    , eq_num_of_tokens
    , eq_nav
    , eq_share_volume
    , coalesce(eq_convertible_debt, 0) + coalesce(eq_non_convertible_debt, 0) as eq_debt
    , eq_ev
    , eq_market_cap
    , coalesce((coalesce(eq_convertible_debt, 0) + coalesce(eq_non_convertible_debt, 0)) / nullif(eq_nav, 0), 0) as eq_debt_by_nav
    , eq_m_nav
    , eq_historical_volatility
    , eq_fully_diluted_market_cap
    , eq_fully_diluted_shares
    , eq_convertible_debt
    , eq_convertible_debt_shares
    , coalesce(eq_non_convertible_debt, 0) as eq_non_convertible_debt
    , coalesce(eq_warrants, 0) as eq_warrants
    , coalesce(eq_warrant_shares, 0) as eq_warrant_shares
    , coalesce(eq_equity_awards, 0) as eq_equity_awards
    , coalesce(strk_shares_converted, 0) as strk_shares_converted
    , eq_num_of_shares
    , eq_fdm_nav
    , coalesce(eq_num_of_tokens / nullif(eq_num_of_shares, 0), 0) as eq_token_per_share
    , coalesce(eq_latest_cash, 0) as eq_latest_cash
    , eq_ev_mNav
    , eq_fd_ev_mNav
    , eq_nav_per_share
    -- cost basis and PNL metrics
    , eq_tokens_purchased
    , eq_total_cost_basis
    , eq_avg_cost_basis
    , eq_unrealized_pnl
    , eq_unrealized_pnl_pct
    -- MSTR instrument metrics
    , coalesce(strf_notional, 0) + coalesce(strk_notional, 0) + coalesce(strc_notional, 0) + coalesce(strd_notional, 0) as eq_total_preferred_notional
    , coalesce((coalesce(eq_non_convertible_debt, 0) + coalesce(eq_convertible_debt, 0)) / nullif(eq_nav, 0) * 100, 0) as eq_leverage_ratio
    , coalesce((coalesce(eq_non_convertible_debt, 0) + coalesce(eq_convertible_debt, 0) + coalesce(strf_notional, 0) + coalesce(strk_notional, 0) + coalesce(strc_notional, 0) + coalesce(strd_notional, 0)) / nullif(eq_nav, 0) * 100, 0) as eq_amplification_ratio
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from {{ ref('fact_mstr_fundamental_metrics') }}
left join strf_data using(date)
left join strk_data using(date)
left join strc_data using(date)
left join strd_data using(date)
where true
    and dayofweek(date) not in (0, 6)  -- Exclude Saturday (6) and Sunday (0)
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=14) }}
