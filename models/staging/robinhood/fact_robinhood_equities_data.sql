{{ 
    config(
        materialized="table",
        snowflake_warehouse="ROBINHOOD"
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
    where metric in ( 'total_net_revenues' -- revenue
                     -- Cost of Revenue
                    , 'brokerage_and_transaction'
                    , 'operations'
                    -- Net Income
                    , 'net_loss_income'
                    -- EBITDA
                    , 'adjusted_ebitda'
                    , 'ebitda'
                    -- Cash and Cash Equivalents
                    , 'cash_and_cash_equivalents'
                    -- Debt
                    , 'long_term_debt'
                    , 'short_term_debt'
                    , 'convertible_notes_non_current'
                    , 'convertible_debt_non_current'
                    , 'convertible_notes_current'
                    -- Total Platform Assets
                    , 'assets_under_custody_auc'
                    -- Oustanding Shares
                    , 'shares_outstanding_class_a'
                    , 'shares_outstanding_class_b'
                    , 'outstanding_shares'
                    , 'weighted_average_ordinary_shares_outstanding_basic'
                    , 'weighted_average_ordinary_shares_outstanding_diluted'
                )
    and ticker = 'HOOD' and period = 'Three Months Ended' 
)

, manual_trading_volume_monthly as (
    -- https://investors.robinhood.com/static-files/39055449-89e2-47f7-bb16-9e3005c480c9 (publiccomps do not have this data)
    select
        date,
        equity_trading_volume_b_usd,
        crypto_robinhood_app_trading_volume_b_usd,
        crypto_bitstamp_exchange_trading_volume_b_usd
    from values
    ('2024-07-01'::date, 104.4, 5.3, null),
    ('2024-08-01'::date, 96.2, 5.4, null),
    ('2024-09-01'::date, 85.5, 3.7, null),
    ('2024-10-01'::date, 126.4, 5.6, null),
    ('2024-11-01'::date, 147.1, 35.2, null),
    ('2024-12-01'::date, 149.8, 30.2, null),
    ('2025-01-01'::date, 144.7, 20.4, null),
    ('2025-02-01'::date, 142.9, 14.4, null),
    ('2025-03-01'::date, 125.6, 11.3, null),
    ('2025-04-01'::date, 157.8, 8.6, null),
    ('2025-05-01'::date, 180.5, 11.7, null),
    ('2025-06-01'::date, 179.1, 8.0, 6.7),
    ('2025-07-01'::date, 209.1, 16.8, 11.9),
    ('2025-08-01'::date, 199.2, 13.7, 14.4)
  as m(date, equity_trading_volume_b_usd, crypto_robinhood_app_trading_volume_b_usd, crypto_bitstamp_exchange_trading_volume_b_usd)
)

, pivot_metrics as (
    select
        date(period_end) as date
        , company_name
        , file_name
        , fiscal_quarter
        , fiscal_year
        , ticker
        , max(case when metric = 'total_net_revenues' then value end) as total_net_revenues
        , max(case when metric = 'brokerage_and_transaction' then value end) as brokerage_and_transaction
        , max(case when metric = 'operations' then value end) as operations
        , max(case when metric = 'net_loss_income' then value end) as net_loss_income
        , max(case when metric = 'adjusted_ebitda' then value end) as adjusted_ebitda
        , max(case when metric = 'ebitda' then value end) as ebitda
        , max(case when metric = 'cash_and_cash_equivalents' then value end) as cash_and_cash_equivalents
        , coalesce(max(case when metric = 'long_term_debt' then value end), 0) as long_term_debt
        , coalesce(max(case when metric = 'short_term_debt' then value end), 0) as short_term_debt
        , coalesce(max(case when metric = 'convertible_notes_non_current' then value end), 0) as convertible_notes_non_current
        , coalesce(max(case when metric = 'convertible_debt_non_current' then value end), 0) as convertible_debt_non_current
        , coalesce(max(case when metric = 'convertible_notes_current' then value end), 0) as convertible_notes_current
        , max(case when metric = 'assets_under_custody_auc' then value end) as assets_under_custody_auc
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
        , pm.total_net_revenues * 1000 as total_net_revenues
        , pm.brokerage_and_transaction * 1000 as brokerage_and_transaction
        , pm.operations * 1000 as operations
        , (total_net_revenues - brokerage_and_transaction - operations) * 1000 as gross_profit
        , pm.net_loss_income * 1000 as net_loss_income
        , pm.adjusted_ebitda * 1000 as adjusted_ebitda
        , pm.ebitda * 1000 as ebitda
        , pm.cash_and_cash_equivalents * 1000 as cash_and_cash_equivalents
        , pm.long_term_debt * 1000 as long_term_debt
        , pm.short_term_debt * 1000 as short_term_debt
        , pm.convertible_notes_non_current * 1000 as convertible_notes_non_current
        , pm.convertible_debt_non_current * 1000 as convertible_debt_non_current
        , pm.convertible_notes_current * 1000 as convertible_notes_current
        , pm.assets_under_custody_auc * 1000 as assets_under_custody_auc
        , pm.shares_outstanding_class_a as shares_outstanding_class_a
        , pm.shares_outstanding_class_b as shares_outstanding_class_b
        , pm.outstanding_shares as outstanding_shares
        , pm.weighted_average_ordinary_shares_outstanding_basic as weighted_average_ordinary_shares_outstanding_basic
        , pm.weighted_average_ordinary_shares_outstanding_diluted as weighted_average_ordinary_shares_outstanding_diluted
        , mm.equity_trading_volume_b_usd * 1000000000 as equity_trading_volume_b_usd
        , mm.crypto_robinhood_app_trading_volume_b_usd * 1000000000 as crypto_robinhood_app_trading_volume_b_usd
        , mm.crypto_bitstamp_exchange_trading_volume_b_usd * 1000000000 as crypto_bitstamp_exchange_trading_volume_b_usd
    from date_spine ds
    left join pivot_metrics pm
    on pm.date = ds.date
    left join manual_trading_volume_monthly mm
    on ds.date = mm.date
)
, forward_fill_data as (
    select
        date
        , last_value(company_name) ignore nulls over (order by date rows between unbounded preceding and current row) as company_name
        , last_value(file_name) ignore nulls over (order by date rows between unbounded preceding and current row) as file_name
        , last_value(fiscal_quarter) ignore nulls over (order by date rows between unbounded preceding and current row) as fiscal_quarter
        , last_value(fiscal_year) ignore nulls over (order by date rows between unbounded preceding and current row) as fiscal_year
        , last_value(ticker) ignore nulls over (order by date rows between unbounded preceding and current row) as ticker
        , last_value(total_net_revenues) ignore nulls over (order by date rows between unbounded preceding and current row) as total_net_revenues
        , last_value(brokerage_and_transaction) ignore nulls over (order by date rows between unbounded preceding and current row) as brokerage_and_transaction
        , last_value(operations) ignore nulls over (order by date rows between unbounded preceding and current row) as operations
        , last_value(gross_profit) ignore nulls over (order by date rows between unbounded preceding and current row) as gross_profit
        , last_value(net_loss_income) ignore nulls over (order by date rows between unbounded preceding and current row) as net_loss_income
        , last_value(adjusted_ebitda) ignore nulls over (order by date rows between unbounded preceding and current row) as adjusted_ebitda
        , last_value(ebitda) ignore nulls over (order by date rows between unbounded preceding and current row) as ebitda
        , last_value(cash_and_cash_equivalents) ignore nulls over (order by date rows between unbounded preceding and current row) as cash_and_cash_equivalents
        , last_value(long_term_debt) ignore nulls over (order by date rows between unbounded preceding and current row) as long_term_debt
        , last_value(short_term_debt) ignore nulls over (order by date rows between unbounded preceding and current row) as short_term_debt
        , last_value(convertible_notes_non_current) ignore nulls over (order by date rows between unbounded preceding and current row) as convertible_notes_non_current
        , last_value(convertible_debt_non_current) ignore nulls over (order by date rows between unbounded preceding and current row) as convertible_debt_non_current
        , last_value(convertible_notes_current) ignore nulls over (order by date rows between unbounded preceding and current row) as convertible_notes_current
        , last_value(assets_under_custody_auc) ignore nulls over (order by date rows between unbounded preceding and current row) as assets_under_custody_auc
        , last_value(shares_outstanding_class_a) ignore nulls over (order by date rows between unbounded preceding and current row) as shares_outstanding_class_a
        , last_value(shares_outstanding_class_b) ignore nulls over (order by date rows between unbounded preceding and current row) as shares_outstanding_class_b
        , last_value(outstanding_shares) ignore nulls over (order by date rows between unbounded preceding and current row) as outstanding_shares
        , last_value(weighted_average_ordinary_shares_outstanding_basic) ignore nulls over (order by date rows between unbounded preceding and current row) as weighted_average_ordinary_shares_outstanding_basic
        , last_value(weighted_average_ordinary_shares_outstanding_diluted) ignore nulls over (order by date rows between unbounded preceding and current row) as weighted_average_ordinary_shares_outstanding_diluted
        , last_value(equity_trading_volume_b_usd) ignore nulls over (order by date rows between unbounded preceding and current row) as equity_trading_volume_b_usd
        , last_value(crypto_robinhood_app_trading_volume_b_usd) ignore nulls over (order by date rows between unbounded preceding and current row) as crypto_robinhood_app_trading_volume_b_usd
        , last_value(crypto_bitstamp_exchange_trading_volume_b_usd) ignore nulls over (order by date rows between unbounded preceding and current row) as crypto_bitstamp_exchange_trading_volume_b_usd
    from data_with_gaps
)
select
    date
    , company_name
    , file_name
    , fiscal_quarter
    , fiscal_year
    , ticker
    , total_net_revenues as revenue
    , brokerage_and_transaction
    , operations
    , gross_profit
    , net_loss_income as net_income
    , adjusted_ebitda
    , ebitda
    , cash_and_cash_equivalents
    , long_term_debt
    , short_term_debt
    , convertible_notes_non_current
    , convertible_debt_non_current
    , convertible_notes_current
    , assets_under_custody_auc
    , shares_outstanding_class_a
    , shares_outstanding_class_b
    , outstanding_shares
    , weighted_average_ordinary_shares_outstanding_basic
    , weighted_average_ordinary_shares_outstanding_diluted
    , equity_trading_volume_b_usd
    , crypto_robinhood_app_trading_volume_b_usd
    , crypto_bitstamp_exchange_trading_volume_b_usd
    , case
        when equity_trading_volume_b_usd is null
            and crypto_robinhood_app_trading_volume_b_usd is null
            and crypto_bitstamp_exchange_trading_volume_b_usd is null
        then null
        else coalesce(equity_trading_volume_b_usd, 0) +
             coalesce(crypto_robinhood_app_trading_volume_b_usd, 0) +
             coalesce(crypto_bitstamp_exchange_trading_volume_b_usd, 0)
    end as volume
from forward_fill_data
order by date desc