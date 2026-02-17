{{
    config(
        materialized="table",
        database="GOLD",
        schema="SCREENER",
        snowflake_warehouse="EQUITIES_L",
        cluster_by=["asset_type", "metric_date"],
        tags=["nextgen_screener"]
    )
}}

/*
    Unified Screener Metrics - For equity and token fundamental metrics.
*/

-- Equity metrics
select
    asset_id,
    artemis_id,
    ticker,
    coingecko_id,
    name,
    asset_type,

    -- LTM metrics
    ltm_revenue,
    ltm_ebitda,
    ltm_net_income,
    ltm_gross_profit,

    -- Annualized metrics
    annualized_revenue,
    annualized_ebitda,
    annualized_net_income,
    annualized_gross_profit,

    -- YoY Growth metrics
    ltm_revenue_growth_yoy_pct,
    ltm_ebitda_growth_yoy_pct,
    ltm_net_income_growth_yoy_pct,
    ltm_gross_profit_growth_yoy_pct,

    -- Annualized revenue growth
    annualized_revenue_growth,

    -- Latest quarter margin metrics
    ebitda_pct,
    net_income_pct,

    -- Balance sheet data (for API to calculate market cap, EV, ratios)
    shares_outstanding,
    total_debt,
    cash,

    metric_date
from {{ ref('fact_screener_equity_metrics') }}

union all

-- Token metrics
select
    asset_id,
    artemis_id,
    ticker,
    coingecko_id,
    name,
    asset_type,

    -- LTM metrics
    ltm_revenue,
    ltm_ebitda,
    ltm_net_income,
    ltm_gross_profit,

    -- Annualized metrics
    annualized_revenue,
    annualized_ebitda,
    annualized_net_income,
    annualized_gross_profit,

    -- YoY Growth metrics
    ltm_revenue_growth_yoy_pct,
    ltm_ebitda_growth_yoy_pct,
    ltm_net_income_growth_yoy_pct,
    ltm_gross_profit_growth_yoy_pct,

    -- Annualized revenue growth (not applicable for tokens)
    annualized_revenue_growth,

    -- Latest quarter margin metrics (not applicable for tokens)
    ebitda_pct,
    net_income_pct,

    -- Balance sheet data (not applicable for tokens)
    shares_outstanding,
    total_debt,
    cash,

    metric_date
from {{ ref('fact_screener_token_metrics') }}
