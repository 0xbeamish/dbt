{{ 
    config(
        materialized="table",
        snowflake_warehouse="COINBASE"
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
    where metric in ( 'net_revenue' -- revenue
                    , 'other_revenue' -- revenue
                     -- Cost of Revenue
                    , 'transaction_expense'
                    -- Net Income
                    , 'net_loss_income'
                    -- Adjusted Metrics
                    , 'adjusted_ebitda'
                    , 'adjusted_net_income'
                    -- Cash and Cash Equivalents
                    , 'cash_and_cash_equivalents'
                    -- Debt
                    , 'long_term_debt'
                    , 'short_term_debt'
                    , 'crypto_asset_borrowings_current'
                    , 'convertible_notes_non_current'
                    , 'convertible_debt_non_current'
                    , 'convertible_notes_current'
                    -- Oustanding Shares
                    , 'shares_outstanding_class_a'
                    , 'shares_outstanding_class_b'
                    , 'outstanding_shares'
                    , 'weighted_average_ordinary_shares_outstanding_basic'
                    , 'weighted_average_ordinary_shares_outstanding_diluted'
                )
    and ticker = 'COIN' and period = 'Three Months Ended' 
)

, pivot_metrics as (
    select
        date(period_end) as date
        , company_name
        , file_name
        , fiscal_quarter
        , fiscal_year
        , ticker
        , max(case when metric = 'net_revenue' then value end) as net_revenue
        , max(case when metric = 'other_revenue' then value end) as other_revenue
        , max(case when metric = 'transaction_expense' then value end) as transaction_expense
        , max(case when metric = 'net_loss_income' then value end) as net_loss_income
        , max(case when metric = 'adjusted_ebitda' then value end) as adjusted_ebitda
        , max(case when metric = 'adjusted_net_income' then value end) as adjusted_net_income
        , max(case when metric = 'cash_and_cash_equivalents' then value end) as cash_and_cash_equivalents
        , coalesce(max(case when metric = 'long_term_debt' then value end), 0) as long_term_debt
        , coalesce(max(case when metric = 'short_term_debt' then value end), 0) as short_term_debt
        , coalesce(max(case when metric = 'crypto_asset_borrowings_current' then value end), 0) as crypto_asset_borrowings_current
        , coalesce(max(case when metric = 'convertible_notes_non_current' then value end), 0) as convertible_notes_non_current
        , coalesce(max(case when metric = 'convertible_debt_non_current' then value end), 0) as convertible_debt_non_current
        , coalesce(max(case when metric = 'convertible_notes_current' then value end), 0) as convertible_notes_current
        , max(case when metric = 'shares_outstanding_class_a' then value end) as shares_outstanding_class_a
        , max(case when metric = 'shares_outstanding_class_b' then value end) as shares_outstanding_class_b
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
        , pm.net_revenue * 1000 as net_revenue
        , pm.other_revenue * 1000 as other_revenue
        , (pm.net_revenue + pm.other_revenue) * 1000 as revenue
        , pm.transaction_expense * 1000 as transaction_expense
        , ((pm.net_revenue + pm.other_revenue) - pm.transaction_expense) * 1000 as gross_profit
        , pm.net_loss_income * 1000 as net_loss_income
        , pm.adjusted_ebitda * 1000 as adjusted_ebitda
        , pm.adjusted_net_income * 1000 as adjusted_net_income
        , pm.cash_and_cash_equivalents * 1000 as cash_and_cash_equivalents
        , pm.long_term_debt * 1000 as long_term_debt
        , pm.short_term_debt * 1000 as short_term_debt
        , pm.convertible_notes_non_current * 1000 as convertible_notes_non_current
        , pm.convertible_debt_non_current * 1000 as convertible_debt_non_current
        , pm.convertible_notes_current * 1000 as convertible_notes_current
        , pm.crypto_asset_borrowings_current * 1000 as crypto_asset_borrowings_current
        , pm.shares_outstanding_class_a as shares_outstanding_class_a
        , pm.shares_outstanding_class_b as shares_outstanding_class_b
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
        , last_value(net_revenue) ignore nulls over (order by date rows between unbounded preceding and current row) as net_revenue
        , last_value(other_revenue) ignore nulls over (order by date rows between unbounded preceding and current row) as other_revenue
        , last_value(revenue) ignore nulls over (order by date rows between unbounded preceding and current row) as revenue
        , last_value(transaction_expense) ignore nulls over (order by date rows between unbounded preceding and current row) as transaction_expense
        , last_value(gross_profit) ignore nulls over (order by date rows between unbounded preceding and current row) as gross_profit
        , last_value(net_loss_income) ignore nulls over (order by date rows between unbounded preceding and current row) as net_loss_income
        , last_value(adjusted_ebitda) ignore nulls over (order by date rows between unbounded preceding and current row) as adjusted_ebitda
        , last_value(adjusted_net_income) ignore nulls over (order by date rows between unbounded preceding and current row) as adjusted_net_income
        , last_value(cash_and_cash_equivalents) ignore nulls over (order by date rows between unbounded preceding and current row) as cash_and_cash_equivalents
        , last_value(long_term_debt) ignore nulls over (order by date rows between unbounded preceding and current row) as long_term_debt
        , last_value(short_term_debt) ignore nulls over (order by date rows between unbounded preceding and current row) as short_term_debt
        , last_value(convertible_notes_non_current) ignore nulls over (order by date rows between unbounded preceding and current row) as convertible_notes_non_current
        , last_value(convertible_debt_non_current) ignore nulls over (order by date rows between unbounded preceding and current row) as convertible_debt_non_current
        , last_value(convertible_notes_current) ignore nulls over (order by date rows between unbounded preceding and current row) as convertible_notes_current
        , last_value(crypto_asset_borrowings_current) ignore nulls over (order by date rows between unbounded preceding and current row) as crypto_asset_borrowings_current
        , last_value(shares_outstanding_class_a) ignore nulls over (order by date rows between unbounded preceding and current row) as shares_outstanding_class_a
        , last_value(shares_outstanding_class_b) ignore nulls over (order by date rows between unbounded preceding and current row) as shares_outstanding_class_b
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
    , net_revenue
    , other_revenue
    , revenue
    , transaction_expense
    , gross_profit
    , net_loss_income
    , adjusted_ebitda
    , adjusted_net_income
    , cash_and_cash_equivalents
    , long_term_debt
    , short_term_debt
    , crypto_asset_borrowings_current
    , convertible_notes_non_current
    , convertible_debt_non_current
    , convertible_notes_current
    , shares_outstanding_class_a
    , shares_outstanding_class_b
    , outstanding_shares
    , weighted_average_ordinary_shares_outstanding_basic
    , weighted_average_ordinary_shares_outstanding_diluted
from forward_fill_data
order by date desc