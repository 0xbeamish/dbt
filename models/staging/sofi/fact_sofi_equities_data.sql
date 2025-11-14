{{ 
    config(
        materialized="table",
        snowflake_warehouse="SOFI"
    )
}}

with publiccomps_data as (
    select
        period_end
        , company_name
        , file_name
        , fiscal_quarter
        , fiscal_year
        , metric
        , metric_full_name
        , ticker
        , value
    from {{ ref("fact_publiccomps_data") }}
    where metric in ( 'total_net_revenue' -- revenue
                     -- Cost of Revenue
                    , 'cost_of_operations'
                    -- Net Income
                    , 'net_loss_income'
                    -- Adjusted Metrics
                    , 'adjusted_ebitda'
                    -- Cash and Cash Equivalents
                    , 'cash_and_cash_equivalents'
                    -- Debt
                    , 'long_term_debt'
                    , 'short_term_debt'
                    , 'other_debt'
                    -- Oustanding Shares
                    , 'outstanding_shares'
                    , 'weighted_average_ordinary_shares_outstanding_basic'
                    , 'weighted_average_ordinary_shares_outstanding_diluted'
                )
    and ticker = 'SOFI' and period = 'Three Months Ended' 
)

, pivot_metrics as (
    select
        date(period_end) as date
        , company_name
        , file_name
        , fiscal_quarter
        , fiscal_year
        , ticker
        , max(case when metric = 'total_net_revenue' then value end) as total_net_revenue
        , max(case when metric = 'cost_of_operations' then value end) as cost_of_operations
        , max(case when metric = 'net_loss_income' then value end) as net_loss_income
        , max(case when metric = 'adjusted_ebitda' then value end) as adjusted_ebitda
        , max(case when metric = 'cash_and_cash_equivalents' then value end) as cash_and_cash_equivalents
        , coalesce(max(case when metric = 'long_term_debt' then value end), 0) as long_term_debt
        , coalesce(max(case when metric = 'short_term_debt' then value end), 0) as short_term_debt
        , coalesce(max(case when metric = 'other_debt' then value end), 0) as other_debt
        , max(case when metric = 'outstanding_shares' then value end) as outstanding_shares
        , max(case when metric = 'weighted_average_ordinary_shares_outstanding_basic' then value end) as weighted_average_ordinary_shares_outstanding_basic
        , max(case when metric = 'weighted_average_ordinary_shares_outstanding_diluted' then value end) as weighted_average_ordinary_shares_outstanding_diluted
    from publiccomps_data
    group by 1, 2, 3, 4, 5, 6
)

, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date >= (select min(date) from pivot_metrics)
    and date <= to_date(sysdate())
)

, data_with_gaps as (
    select
        ds.date
        , pm.company_name
        , pm.file_name
        , pm.fiscal_quarter
        , pm.fiscal_year
        , pm.ticker
        , pm.total_net_revenue * 1000 as total_net_revenue
        , pm.cost_of_operations * 1000 as cost_of_operations
        , (pm.total_net_revenue - pm.cost_of_operations) * 1000 as gross_profit
        , pm.net_loss_income * 1000 as net_loss_income
        , pm.adjusted_ebitda * 1000 as adjusted_ebitda
        , pm.cash_and_cash_equivalents * 1000 as cash_and_cash_equivalents
        , pm.long_term_debt * 1000 as long_term_debt
        , pm.short_term_debt * 1000 as short_term_debt
        , pm.other_debt * 1000 as other_debt
        , pm.outstanding_shares as outstanding_shares
        , pm.weighted_average_ordinary_shares_outstanding_basic as weighted_average_ordinary_shares_outstanding_basic
        , pm.weighted_average_ordinary_shares_outstanding_diluted as weighted_average_ordinary_shares_outstanding_diluted
    from date_spine ds
    left join pivot_metrics pm
    on pm.date = ds.date
)
, forward_fill_data as (
    select
        date
        , last_value(company_name) ignore nulls over (order by date rows between unbounded preceding and current row) as company_name
        , last_value(file_name) ignore nulls over (order by date rows between unbounded preceding and current row) as file_name
        , last_value(fiscal_quarter) ignore nulls over (order by date rows between unbounded preceding and current row) as fiscal_quarter
        , last_value(fiscal_year) ignore nulls over (order by date rows between unbounded preceding and current row) as fiscal_year
        , last_value(ticker) ignore nulls over (order by date rows between unbounded preceding and current row) as ticker
        , last_value(total_net_revenue) ignore nulls over (order by date rows between unbounded preceding and current row) as total_net_revenue
        , last_value(cost_of_operations) ignore nulls over (order by date rows between unbounded preceding and current row) as cost_of_operations
        , last_value(gross_profit) ignore nulls over (order by date rows between unbounded preceding and current row) as gross_profit
        , last_value(net_loss_income) ignore nulls over (order by date rows between unbounded preceding and current row) as net_loss_income
        , last_value(adjusted_ebitda) ignore nulls over (order by date rows between unbounded preceding and current row) as adjusted_ebitda
        , last_value(cash_and_cash_equivalents) ignore nulls over (order by date rows between unbounded preceding and current row) as cash_and_cash_equivalents
        , last_value(long_term_debt) ignore nulls over (order by date rows between unbounded preceding and current row) as long_term_debt
        , last_value(short_term_debt) ignore nulls over (order by date rows between unbounded preceding and current row) as short_term_debt
        , last_value(other_debt) ignore nulls over (order by date rows between unbounded preceding and current row) as other_debt
        , last_value(outstanding_shares) ignore nulls over (order by date rows between unbounded preceding and current row) as outstanding_shares
        , last_value(weighted_average_ordinary_shares_outstanding_basic) ignore nulls over (order by date rows between unbounded preceding and current row) as weighted_average_ordinary_shares_outstanding_basic
        , last_value(weighted_average_ordinary_shares_outstanding_diluted) ignore nulls over (order by date rows between unbounded preceding and current row) as weighted_average_ordinary_shares_outstanding_diluted
    from data_with_gaps
)
select
    date
    , company_name
    , file_name
    , fiscal_quarter
    , fiscal_year
    , ticker
    , total_net_revenue
    , cost_of_operations
    , gross_profit
    , net_loss_income
    , adjusted_ebitda
    , cash_and_cash_equivalents
    , long_term_debt
    , short_term_debt
    , other_debt
    , outstanding_shares
    , weighted_average_ordinary_shares_outstanding_basic
    , weighted_average_ordinary_shares_outstanding_diluted
from forward_fill_data
order by date desc