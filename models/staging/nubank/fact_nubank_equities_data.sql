{{ 
    config(
        materialized="table",
        snowflake_warehouse="NUBANK"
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
    where metric in ( 'interest_income_and_gains_losses_on_financial_instruments' -- revenue
                    , 'fee_and_commission_income' -- revenue
                    , 'total_revenue' -- revenue
                     -- Cost of Revenue
                    , 'total_cost_of_financial_and_transactional_services_provided'
                    , 'gross_profit'
                    -- Net Income
                    , 'net_loss_income'
                    -- Adjusted Metrics
                    , 'total_income_taxes'
                    , 'interest_and_other_financial_expenses'
                    , 'depreciation_and_amortization'
                    -- Cash and Cash Equivalents
                    , 'cash_and_cash_equivalents'
                    -- Debt
                    , 'long_term_debt'
                    , 'short_term_debt'
                    , 'deposits_debt'
                    , 'convertible_notes_non_current'
                    , 'convertible_debt_non_current'
                    , 'convertible_notes_current'
                    -- Oustanding Shares
                    , 'class_a_ordinary_shares'
                    , 'class_b_ordinary_shares'
                    , 'outstanding_shares'
                    , 'weighted_average_ordinary_shares_outstanding_basic'
                    , 'weighted_average_ordinary_shares_outstanding_diluted'
                )
    and ticker = 'NU' and period = 'Three Months Ended' 
)

, pivot_metrics as (
    select
        date(period_end) as date
        , company_name
        , file_name
        , fiscal_quarter
        , fiscal_year
        , ticker
        , max(case when metric = 'interest_income_and_gains_losses_on_financial_instruments' then value end) as interest_income_and_gains_losses_on_financial_instruments
        , max(case when metric = 'fee_and_commission_income' then value end) as fee_and_commission_income
        , max(case when metric = 'total_revenue' then value end) as total_revenue
        , max(case when metric = 'total_cost_of_financial_and_transactional_services_provided' then value end) as total_cost_of_financial_and_transactional_services_provided
        , max(case when metric = 'gross_profit' then value end) as gross_profit
        , max(case when metric = 'net_loss_income' then value end) as net_loss_income
        , max(case when metric = 'total_income_taxes' then value end) as total_income_taxes
        , max(case when metric = 'interest_and_other_financial_expenses' then value end) as interest_and_other_financial_expenses
        , max(case when metric = 'depreciation_and_amortization' then value end) as depreciation_and_amortization
        , max(case when metric = 'cash_and_cash_equivalents' then value end) as cash_and_cash_equivalents
        , coalesce(max(case when metric = 'long_term_debt' then value end), 0) as long_term_debt
        , coalesce(max(case when metric = 'short_term_debt' then value end), 0) as short_term_debt
        , coalesce(max(case when metric = 'deposits_debt' then value end), 0) as deposits_debt
        , coalesce(max(case when metric = 'convertible_notes_non_current' then value end), 0) as convertible_notes_non_current
        , coalesce(max(case when metric = 'convertible_debt_non_current' then value end), 0) as convertible_debt_non_current
        , coalesce(max(case when metric = 'convertible_notes_current' then value end), 0) as convertible_notes_current
        , max(case when metric = 'class_a_ordinary_shares' then value end) as class_a_ordinary_shares
        , max(case when metric = 'class_b_ordinary_shares' then value end) as class_b_ordinary_shares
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
        , pm.interest_income_and_gains_losses_on_financial_instruments * 1000 as interest_income_and_gains_losses_on_financial_instruments
        , pm.fee_and_commission_income * 1000 as fee_and_commission_income
        , pm.total_revenue * 1000 as total_revenue
        , pm.total_cost_of_financial_and_transactional_services_provided * 1000 as total_cost_of_financial_and_transactional_services_provided
        , pm.gross_profit * 1000 as gross_profit
        , pm.net_loss_income * 1000 as net_loss_income
        , pm.total_income_taxes * 1000 as total_income_taxes
        , pm.interest_and_other_financial_expenses * 1000 as interest_and_other_financial_expenses
        , pm.depreciation_and_amortization * 1000 as depreciation_and_amortization
        , (pm.net_loss_income + pm.total_income_taxes + pm.interest_and_other_financial_expenses + pm.depreciation_and_amortization) * 1000 as ebitda
        , pm.cash_and_cash_equivalents * 1000 as cash_and_cash_equivalents
        , pm.long_term_debt * 1000 as long_term_debt
        , pm.short_term_debt * 1000 as short_term_debt
        , pm.convertible_notes_non_current * 1000 as convertible_notes_non_current
        , pm.convertible_debt_non_current * 1000 as convertible_debt_non_current
        , pm.convertible_notes_current * 1000 as convertible_notes_current
        , pm.deposits_debt * 1000 as deposits_debt
        , pm.class_a_ordinary_shares as class_a_ordinary_shares
        , pm.class_b_ordinary_shares as class_b_ordinary_shares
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
        , last_value(interest_income_and_gains_losses_on_financial_instruments) ignore nulls over (order by date rows between unbounded preceding and current row) as interest_income_and_gains_losses_on_financial_instruments
        , last_value(fee_and_commission_income) ignore nulls over (order by date rows between unbounded preceding and current row) as fee_and_commission_income
        , last_value(total_revenue) ignore nulls over (order by date rows between unbounded preceding and current row) as total_revenue
        , last_value(total_cost_of_financial_and_transactional_services_provided) ignore nulls over (order by date rows between unbounded preceding and current row) as total_cost_of_financial_and_transactional_services_provided
        , last_value(gross_profit) ignore nulls over (order by date rows between unbounded preceding and current row) as gross_profit
        , last_value(net_loss_income) ignore nulls over (order by date rows between unbounded preceding and current row) as net_loss_income
        , last_value(total_income_taxes) ignore nulls over (order by date rows between unbounded preceding and current row) as total_income_taxes
        , last_value(interest_and_other_financial_expenses) ignore nulls over (order by date rows between unbounded preceding and current row) as interest_and_other_financial_expenses
        , last_value(depreciation_and_amortization) ignore nulls over (order by date rows between unbounded preceding and current row) as depreciation_and_amortization
        , last_value(ebitda) ignore nulls over (order by date rows between unbounded preceding and current row) as ebitda
        , last_value(cash_and_cash_equivalents) ignore nulls over (order by date rows between unbounded preceding and current row) as cash_and_cash_equivalents
        , last_value(long_term_debt) ignore nulls over (order by date rows between unbounded preceding and current row) as long_term_debt
        , last_value(short_term_debt) ignore nulls over (order by date rows between unbounded preceding and current row) as short_term_debt
        , last_value(convertible_notes_non_current) ignore nulls over (order by date rows between unbounded preceding and current row) as convertible_notes_non_current
        , last_value(convertible_debt_non_current) ignore nulls over (order by date rows between unbounded preceding and current row) as convertible_debt_non_current
        , last_value(convertible_notes_current) ignore nulls over (order by date rows between unbounded preceding and current row) as convertible_notes_current
        , last_value(deposits_debt) ignore nulls over (order by date rows between unbounded preceding and current row) as deposits_debt
        , last_value(class_a_ordinary_shares) ignore nulls over (order by date rows between unbounded preceding and current row) as class_a_ordinary_shares
        , last_value(class_b_ordinary_shares) ignore nulls over (order by date rows between unbounded preceding and current row) as class_b_ordinary_shares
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
    , interest_income_and_gains_losses_on_financial_instruments
    , fee_and_commission_income
    , total_revenue
    , total_cost_of_financial_and_transactional_services_provided
    , gross_profit
    , net_loss_income
    , total_income_taxes
    , interest_and_other_financial_expenses
    , depreciation_and_amortization
    , ebitda
    , cash_and_cash_equivalents
    , long_term_debt
    , short_term_debt
    , deposits_debt
    , convertible_notes_non_current
    , convertible_debt_non_current
    , convertible_notes_current
    , class_a_ordinary_shares
    , class_b_ordinary_shares
    , outstanding_shares
    , weighted_average_ordinary_shares_outstanding_basic
    , weighted_average_ordinary_shares_outstanding_diluted
from forward_fill_data
order by date desc