{{
    config(
        materialized="incremental",
        snowflake_warehouse="asst",
        database="RESULTS",
        schema="EZ_METRICS",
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
sata_data as (
    select date, sata_notional
    from {{ ref('fact_sata_fundamental_metrics') }}
)
select
    date
    , market_cap as mc
    , nav
    , fully_diluted_shares
    , fully_diluted_market_cap
    , coalesce(convertible_debt, 0) as convertible_debt
    , coalesce(convertible_debt_shares, 0) as convertible_debt_shares
    , coalesce(non_convertible_debt, 0) as non_convertible_debt
    , coalesce(eq_warrants, 0) as eq_warrants
    , coalesce(eq_warrant_shares, 0) as eq_warrant_shares
    , num_of_tokens
    , num_of_shares
    , share_price
    , token_price
    , share_volume
    , historical_volatility
    , m_nav
    , fdm_nav
    , coalesce(num_of_tokens / nullif(num_of_shares, 0), 0) as token_per_share
    , coalesce(latest_cash, 0) as latest_cash
    , eq_ev
    , eq_ev_mNav
    , eq_fd_ev_mNav
    , nav_per_share
    -- cost basis and PNL metrics
    , eq_tokens_purchased
    , eq_total_cost_basis
    , eq_avg_cost_basis
    , eq_unrealized_pnl
    , eq_unrealized_pnl_pct
    -- ASST-specific metrics
    , coalesce(sata_notional, 0) as total_preferred_notional
    , coalesce((coalesce(non_convertible_debt, 0) + coalesce(convertible_debt, 0)) / nullif(nav, 0) * 100, 0) as eq_leverage_ratio
    , coalesce((coalesce(non_convertible_debt, 0) + coalesce(convertible_debt, 0) + coalesce(sata_notional, 0)) / nullif(nav, 0) * 100, 0) as eq_amplification_ratio
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from {{ ref('fact_asst_fundamental_metrics') }}
left join sata_data using(date)
where true
    and dayofweek(date) not in (0, 6)  -- Exclude Saturday (6) and Sunday (0)
{{ ez_metrics_incremental('date', backfill_date, custom_healing_days=2) }}
