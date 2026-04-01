{{
    config(
        materialized="incremental",
        snowflake_warehouse="asst",
        database='RESULTS',
        schema='EZ_METRICS',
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
sata_data as (
    select date, eq_sata_notional as sata_notional
    from {{ ref('fact_sata_fundamental_metrics') }}
)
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
    -- ASST-specific metrics
    , coalesce(sata_notional, 0) as eq_total_preferred_notional
    , coalesce((coalesce(eq_non_convertible_debt, 0) + coalesce(eq_convertible_debt, 0)) / nullif(eq_nav, 0) * 100, 0) as eq_leverage_ratio
    , coalesce((coalesce(eq_non_convertible_debt, 0) + coalesce(eq_convertible_debt, 0) + coalesce(sata_notional, 0)) / nullif(eq_nav, 0) * 100, 0) as eq_amplification_ratio
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from {{ ref('fact_asst_fundamental_metrics') }}
left join sata_data using(date)
where true
    and dayofweek(date) not in (0, 6)  -- Exclude Saturday (6) and Sunday (0)
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=14) }}
