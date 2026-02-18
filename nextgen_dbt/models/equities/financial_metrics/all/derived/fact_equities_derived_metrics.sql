{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES",
        snowflake_warehouse="EQUITIES_L",
        cluster_by=["ticker", "date"],
        tags=["nextgen_equities"]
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
, quarterly_metrics as (
    select
        ticker,
        fiscal_year,
        fiscal_period,
        period_end_date,
        metric_key,
        value
    from {{ ref('fact_equities_financial_metrics') }}
    where metric_key in ('total_revenues', 'ebitda', 'net_income', 'gross_profit')
        and fiscal_period in ('Q1', 'Q2', 'Q3', 'Q4')
        and value is not null
        and include_exclude = 'include'
    qualify row_number() over (
        partition by ticker, fiscal_year, fiscal_period, metric_key
        order by report_date desc
    ) = 1
)
, quarterly_data as (
    select
        ticker,
        fiscal_year,
        fiscal_period,
        case fiscal_period
            when 'Q1' then 1
            when 'Q2' then 2
            when 'Q3' then 3
            when 'Q4' then 4
        end as fiscal_period_order,
        max(period_end_date) as period_end_date,
        max(case when metric_key = 'total_revenues' then value end) as quarterly_revenue,
        max(case when metric_key = 'ebitda' then value end) as quarterly_ebitda,
        max(case when metric_key = 'net_income' then value end) as quarterly_net_income,
        max(case when metric_key = 'gross_profit' then value end) as quarterly_gross_profit
    from quarterly_metrics
    group by ticker, fiscal_year, fiscal_period
)
, ltm_calculations as (
    select
        ticker,
        period_end_date,
        fiscal_year,
        fiscal_period,
        fiscal_period_order,
        quarterly_revenue,
        quarterly_ebitda,
        quarterly_net_income,
        quarterly_gross_profit,
        sum(quarterly_revenue) over (
            partition by ticker
            order by fiscal_year, fiscal_period_order
            rows between 3 preceding and current row
        ) as ltm_revenue,
        sum(quarterly_ebitda) over (
            partition by ticker
            order by fiscal_year, fiscal_period_order
            rows between 3 preceding and current row
        ) as ltm_ebitda,
        sum(quarterly_net_income) over (
            partition by ticker
            order by fiscal_year, fiscal_period_order
            rows between 3 preceding and current row
        ) as ltm_net_income,
        sum(quarterly_gross_profit) over (
            partition by ticker
            order by fiscal_year, fiscal_period_order
            rows between 3 preceding and current row
        ) as ltm_gross_profit,
        count(*) over (
            partition by ticker
            order by fiscal_year, fiscal_period_order
            rows between 3 preceding and current row
        ) as quarters_count
    from quarterly_data
)
, ltm_with_prior as (
    select
        ticker,
        period_end_date,
        fiscal_year,
        fiscal_period,
        fiscal_period_order,
        quarterly_revenue,
        quarterly_ebitda,
        quarterly_net_income,
        quarterly_gross_profit,
        ltm_revenue,
        ltm_ebitda,
        ltm_net_income,
        ltm_gross_profit,
        quarters_count,
        lag(ltm_revenue, 4) over (
            partition by ticker
            order by fiscal_year, fiscal_period_order
        ) as prior_ltm_revenue,
        lag(ltm_ebitda, 4) over (
            partition by ticker
            order by fiscal_year, fiscal_period_order
        ) as prior_ltm_ebitda,
        lag(ltm_net_income, 4) over (
            partition by ticker
            order by fiscal_year, fiscal_period_order
        ) as prior_ltm_net_income,
        lag(ltm_gross_profit, 4) over (
            partition by ticker
            order by fiscal_year, fiscal_period_order
        ) as prior_ltm_gross_profit,
        lag(quarterly_revenue, 4) over (
            partition by ticker
            order by fiscal_year, fiscal_period_order
        ) as prior_quarterly_revenue
    from ltm_calculations
    where quarters_count = 4
)
, latest_metrics as (
    select
        ticker,
        period_end_date as metric_date,

        -- LTM metrics (sum of last 4 quarters)
        ltm_revenue,
        ltm_ebitda,
        ltm_net_income,
        ltm_gross_profit,

        -- Annualized metrics (latest quarter x 4)
        quarterly_revenue * 4 as annualized_revenue,
        quarterly_ebitda * 4 as annualized_ebitda,
        quarterly_net_income * 4 as annualized_net_income,
        quarterly_gross_profit * 4 as annualized_gross_profit,

        -- YoY Growth (as decimals, e.g., 0.186 = 18.6%)
        case
            when prior_ltm_revenue is not null and prior_ltm_revenue != 0
            then (ltm_revenue - prior_ltm_revenue) / abs(prior_ltm_revenue)
            else null
        end as ltm_revenue_growth_yoy_pct,

        case
            when prior_ltm_ebitda is not null and prior_ltm_ebitda != 0
            then (ltm_ebitda - prior_ltm_ebitda) / abs(prior_ltm_ebitda)
            else null
        end as ltm_ebitda_growth_yoy_pct,

        case
            when prior_ltm_net_income is not null and prior_ltm_net_income != 0
            then (ltm_net_income - prior_ltm_net_income) / abs(prior_ltm_net_income)
            else null
        end as ltm_net_income_growth_yoy_pct,

        case
            when prior_ltm_gross_profit is not null and prior_ltm_gross_profit != 0
            then (ltm_gross_profit - prior_ltm_gross_profit) / abs(prior_ltm_gross_profit)
            else null
        end as ltm_gross_profit_growth_yoy_pct,

        -- Annualized revenue growth (current quarter vs same quarter last year)
        case
            when prior_quarterly_revenue is not null and prior_quarterly_revenue != 0
            then (quarterly_revenue - prior_quarterly_revenue) / abs(prior_quarterly_revenue)
            else null
        end as annualized_revenue_growth,

        -- Latest quarter margins
        case
            when quarterly_revenue is not null and quarterly_revenue != 0
            then quarterly_ebitda / quarterly_revenue
            else null
        end as latest_quarter_ebitda_pct,

        case
            when quarterly_revenue is not null and quarterly_revenue != 0
            then quarterly_net_income / quarterly_revenue
            else null
        end as latest_quarter_net_income_pct

    from ltm_with_prior
    qualify row_number() over (
        partition by ticker
        order by fiscal_year desc, fiscal_period_order desc
    ) = 1
)
, all_derived_metrics as (
    -- LTM metrics
    select 'ltm_revenue' as metric_key, 'LTM Revenue' as metric_friendly_name, ticker, ltm_revenue as value, metric_date as date, 'currency' as unit
    from latest_metrics where ltm_revenue is not null
    union all
    select 'ltm_ebitda', 'LTM EBITDA', ticker, ltm_ebitda, metric_date, 'currency'
    from latest_metrics where ltm_ebitda is not null
    union all
    select 'ltm_net_income', 'LTM Net Income', ticker, ltm_net_income, metric_date, 'currency'
    from latest_metrics where ltm_net_income is not null
    union all
    select 'ltm_gross_profit', 'LTM Gross Profit', ticker, ltm_gross_profit, metric_date, 'currency'
    from latest_metrics where ltm_gross_profit is not null

    union all

    -- Annualized metrics
    select 'annualized_revenue', 'Annualized Revenue', ticker, annualized_revenue, metric_date, 'currency'
    from latest_metrics where annualized_revenue is not null
    union all
    select 'annualized_ebitda', 'Annualized EBITDA', ticker, annualized_ebitda, metric_date, 'currency'
    from latest_metrics where annualized_ebitda is not null
    union all
    select 'annualized_net_income', 'Annualized Net Income', ticker, annualized_net_income, metric_date, 'currency'
    from latest_metrics where annualized_net_income is not null
    union all
    select 'annualized_gross_profit', 'Annualized Gross Profit', ticker, annualized_gross_profit, metric_date, 'currency'
    from latest_metrics where annualized_gross_profit is not null

    union all

    -- YoY Growth metrics
    select 'ltm_revenue_growth_yoy_pct', 'LTM Revenue Growth YoY %', ticker, ltm_revenue_growth_yoy_pct, metric_date, 'percentage'
    from latest_metrics where ltm_revenue_growth_yoy_pct is not null
    union all
    select 'ltm_ebitda_growth_yoy_pct', 'LTM EBITDA Growth YoY %', ticker, ltm_ebitda_growth_yoy_pct, metric_date, 'percentage'
    from latest_metrics where ltm_ebitda_growth_yoy_pct is not null
    union all
    select 'ltm_net_income_growth_yoy_pct', 'LTM Net Income Growth YoY %', ticker, ltm_net_income_growth_yoy_pct, metric_date, 'percentage'
    from latest_metrics where ltm_net_income_growth_yoy_pct is not null
    union all
    select 'ltm_gross_profit_growth_yoy_pct', 'LTM Gross Profit Growth YoY %', ticker, ltm_gross_profit_growth_yoy_pct, metric_date, 'percentage'
    from latest_metrics where ltm_gross_profit_growth_yoy_pct is not null

    union all

    -- Annualized revenue growth
    select 'annualized_revenue_growth', 'Annualized Revenue Growth %', ticker, annualized_revenue_growth, metric_date, 'percentage'
    from latest_metrics where annualized_revenue_growth is not null

    union all

    -- Latest quarter margin metrics
    select 'ebitda_pct', 'EBITDA Margin %', ticker, latest_quarter_ebitda_pct, metric_date, 'percentage'
    from latest_metrics where latest_quarter_ebitda_pct is not null
    union all
    select 'net_income_pct', 'Net Income Margin %', ticker, latest_quarter_net_income_pct, metric_date, 'percentage'
    from latest_metrics where latest_quarter_net_income_pct is not null
)

select
    dm.metric_key,
    dm.metric_friendly_name,
    dm.ticker,
    dm.value,
    dm.date,
    c.sector,
    dm.unit
from all_derived_metrics dm
left join companies c on dm.ticker = c.ticker
