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

with companies as (
    select
        ticker,
        max(company_name) as company_name,
        max(sector) as sector
    from {{ ref('dim_equity_companies') }}
    where is_active = true
    group by ticker
)
, derived_metrics as (
    select
        ticker,
        metric_key,
        value,
        date as metric_date
    from {{ ref('fact_equities_derived_metrics') }}
    where metric_key in (
        'ltm_revenue', 'ltm_ebitda', 'ltm_net_income', 'ltm_gross_profit',
        'annualized_revenue', 'annualized_ebitda', 'annualized_net_income', 'annualized_gross_profit',
        'ltm_revenue_growth_yoy_pct', 'ltm_ebitda_growth_yoy_pct', 'ltm_net_income_growth_yoy_pct', 'ltm_gross_profit_growth_yoy_pct',
        'annualized_revenue_growth',
        'ebitda_pct', 'net_income_pct'
    )
)
, financial_metrics as (
    select
        ticker,
        metric_key,
        value,
        period_end_date
    from {{ ref('fact_equities_financial_metrics') }}
    where metric_key in ('total_shares_outstanding', 'long_term_debt', 'current_portion_of_long_term_debt', 'cash_and_equivalents')
        and fiscal_period in ('Q1', 'Q2', 'Q3', 'Q4')
    qualify row_number() over (
        partition by ticker, metric_key
        order by period_end_date desc
    ) = 1
)
, financial_metrics_pivoted as (
    select
        ticker,
        max(case when metric_key = 'total_shares_outstanding' then value end) as shares_outstanding,
        max(case when metric_key = 'long_term_debt' then value end) as long_term_debt,
        max(case when metric_key = 'current_portion_of_long_term_debt' then value end) as current_portion_of_long_term_debt,
        max(case when metric_key = 'cash_and_equivalents' then value end) as cash,
        -- Calculate total debt = long_term_debt + current_portion_of_long_term_debt
        coalesce(max(case when metric_key = 'long_term_debt' then value end), 0) +
        coalesce(max(case when metric_key = 'current_portion_of_long_term_debt' then value end), 0) as total_debt
    from financial_metrics
    group by ticker
)
, all_metrics as (
    select
        ticker,
        metric_key,
        value,
        metric_date
    from derived_metrics
)
, pivoted as (
    select
        ticker,
        -- LTM metrics
        max(case when metric_key = 'ltm_revenue' then value end) as ltm_revenue,
        max(case when metric_key = 'ltm_ebitda' then value end) as ltm_ebitda,
        max(case when metric_key = 'ltm_net_income' then value end) as ltm_net_income,
        max(case when metric_key = 'ltm_gross_profit' then value end) as ltm_gross_profit,
        -- Annualized metrics
        max(case when metric_key = 'annualized_revenue' then value end) as annualized_revenue,
        max(case when metric_key = 'annualized_ebitda' then value end) as annualized_ebitda,
        max(case when metric_key = 'annualized_net_income' then value end) as annualized_net_income,
        max(case when metric_key = 'annualized_gross_profit' then value end) as annualized_gross_profit,
        -- YoY Growth metrics
        max(case when metric_key = 'ltm_revenue_growth_yoy_pct' then value end) as ltm_revenue_growth_yoy_pct,
        max(case when metric_key = 'ltm_ebitda_growth_yoy_pct' then value end) as ltm_ebitda_growth_yoy_pct,
        max(case when metric_key = 'ltm_net_income_growth_yoy_pct' then value end) as ltm_net_income_growth_yoy_pct,
        max(case when metric_key = 'ltm_gross_profit_growth_yoy_pct' then value end) as ltm_gross_profit_growth_yoy_pct,
        -- Annualized revenue growth
        max(case when metric_key = 'annualized_revenue_growth' then value end) as annualized_revenue_growth,
        -- Latest quarter margin metrics
        max(case when metric_key = 'ebitda_pct' then value end) as ebitda_pct,
        max(case when metric_key = 'net_income_pct' then value end) as net_income_pct,
        max(metric_date) as metric_date
    from all_metrics
    group by ticker
)
, all_data as (
    select
        p.ticker,
        -- LTM metrics
        p.ltm_revenue,
        p.ltm_ebitda,
        p.ltm_net_income,
        p.ltm_gross_profit,
        -- Annualized metrics
        p.annualized_revenue,
        p.annualized_ebitda,
        p.annualized_net_income,
        p.annualized_gross_profit,
        -- YoY Growth metrics
        p.ltm_revenue_growth_yoy_pct,
        p.ltm_ebitda_growth_yoy_pct,
        p.ltm_net_income_growth_yoy_pct,
        p.ltm_gross_profit_growth_yoy_pct,
        -- Annualized revenue growth
        p.annualized_revenue_growth,
        -- Latest quarter margin metrics
        p.ebitda_pct,
        p.net_income_pct,
        p.metric_date,
        -- Balance sheet data
        fm.shares_outstanding,
        fm.total_debt,
        fm.cash
    from pivoted p
    left join financial_metrics_pivoted fm on p.ticker = fm.ticker
)
, final as (
select
    'eq-' || lower(p.ticker) as asset_id,
    null as artemis_id,
    p.ticker,
    null as coingecko_id,
    c.company_name as name,
    'equity' as asset_type,

    -- LTM metrics (fundamental data)
    p.ltm_revenue,
    p.ltm_ebitda,
    p.ltm_net_income,
    p.ltm_gross_profit,

    -- Annualized metrics (fundamental data)
    p.annualized_revenue,
    p.annualized_ebitda,
    p.annualized_net_income,
    p.annualized_gross_profit,

    -- YoY Growth metrics (fundamental data)
    p.ltm_revenue_growth_yoy_pct,
    p.ltm_ebitda_growth_yoy_pct,
    p.ltm_net_income_growth_yoy_pct,
    p.ltm_gross_profit_growth_yoy_pct,

    -- Annualized revenue growth
    p.annualized_revenue_growth,

    -- Latest quarter margin metrics
    p.ebitda_pct,
    p.net_income_pct,

    -- Balance sheet data (for API to calculate EV)
    p.shares_outstanding,
    p.total_debt,
    p.cash,

    p.metric_date
from all_data p
inner join companies c on p.ticker = c.ticker
)

select * from final
