{{
    config(
        materialized="incremental",
        snowflake_warehouse="hyperliquid_strategies",
        database="hyperliquid_strategies",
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

select
    date
    , eq_market_cap
    , eq_nav
    , eq_fully_diluted_shares
    , eq_fully_diluted_market_cap
    , coalesce(eq_convertible_debt, 0) as eq_convertible_debt
    , coalesce(eq_convertible_debt_shares, 0) as eq_convertible_debt_shares
    , coalesce(eq_non_convertible_debt, 0) as eq_non_convertible_debt
    , coalesce(eq_warrants, 0) as eq_warrants
    , coalesce(eq_warrant_shares, 0) as eq_warrant_shares
    , eq_num_of_tokens
    , eq_num_of_shares
    , share_price
    , eq_token_price
    , eq_share_volume
    , eq_historical_volatility
    , eq_m_nav
    , eq_fdm_nav
    , coalesce(eq_num_of_tokens / nullif(eq_num_of_shares, 0), 0) as eq_token_per_share
    , coalesce(eq_latest_cash, 0) as eq_latest_cash
    , eq_ev
    , eq_ev_mNav
    , eq_fd_ev_mNav
    , eq_nav_per_share
    -- cost basis and PNL metrics
    , eq_tokens_purchased
    , eq_total_cost_basis
    , eq_avg_cost_basis
    , eq_unrealized_pnl
    , eq_unrealized_pnl_pct
    -- adjusted NAV metrics
    , eq_deferred_tax_liability
    , eq_other_adjustments
    , eq_adjusted_nav
    , eq_adjusted_nav_per_share
    , eq_adjusted_m_nav
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from {{ ref('fact_hyperliquid_strategies_fundamental_metrics') }}
where true
    and dayofweek(date) not in (0, 6)  -- Exclude Saturday (6) and Sunday (0)
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=14) }}
