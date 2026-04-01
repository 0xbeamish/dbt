{{
    config(
        materialized="incremental",
        snowflake_warehouse="PAYPAL",
        database="paypal",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="equities_ez_metrics",
        tags=["equities_ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    equities_metrics as (
        select
            date
            , file_name
            , fiscal_quarter
            , fiscal_year
            , concat(fiscal_quarter, fiscal_year) as fiscal_period
            , total_net_revenue as revenue
            , transaction_expense + transaction_and_loan_losses + sbc_customer_support_and_operations as cost_of_revenue
            , total_net_revenue - cost_of_revenue as gross_profit
            , net_loss_income as net_income
            , cash_and_cash_equivalents
            , long_term_debt
            , short_term_debt
            , outstanding_shares
            , weighted_average_shares_outstanding_basic
            , weighted_average_shares_outstanding_diluted
        from {{ ref("fact_paypal_equities_metrics_all") }}
    )
    , pit_metrics as (
        select
            period_end_date as latest_filing_date
            , total_revenue as revenue
            , transaction_expense as cost_of_revenue
            , total_revenue - transaction_expense as gross_profit
            , net_loss_income as net_income
            , cash_and_cash_equivalents
            , long_term_debt
            , short_term_debt
            , outstanding_shares
            , weighted_average_shares_outstanding_basic
            , weighted_average_shares_outstanding_diluted
        from {{ ref("fact_paypal_equities_metrics_pit") }}
    )
    , annualized_growth_values as ({{ get_annualized_growth_values('fact_paypal_equities_metrics_all', 'date', 'total_revenue') }})
    , equity_data as ({{get_equity_data_with_latest('PYPL')}})
    , paypal as (
    select
    date,
    type,
    transfer_volume,
    transfer_volume * 1e6/ 
    case 
      when extract(year from date) % 4 = 0 
           and (extract(year from date) % 100 != 0 or extract(year from date) % 400 = 0)
      then 366
      else 365
    end as daily_transaction_volume
    from {{ ref("benchmark_seed") }}
    where type = 'PAYPAL'
),
date_boundaries as (
    select 
        min(date) as min_date,
        max(date) as max_date
    from paypal
),

sequence as (
    select seq4() as num
    from table(generator(rowcount => 1e6))  -- Using a constant large number
    where seq4() <= (select datediff(day, min_date, max_date) + 1 from date_boundaries)
),
date_spine as (
    select
        dateadd(day, s.num, d.min_date) as date
    from date_boundaries d
    cross join sequence s
),
-- Get year-end values and prepare for interpolation
year_data as (
    select
        date as year_end,
        lag(date) over (order by date) as prev_year_end,
        daily_transaction_volume as end_volume,
        lag(daily_transaction_volume) over (order by date) as prev_end_volume
    from paypal
),
-- Calculate year boundaries and daily increments
year_metrics as (
    select
        date_trunc('year', year_end) as year_start,
        year_end,
        prev_end_volume,
        end_volume,
        datediff(day, date_trunc('year', year_end), year_end) + 1 as days_in_year,
        (end_volume - prev_end_volume) / nullif(datediff(day, date_trunc('year', year_end), year_end) + 1, 0) as daily_increment
    from year_data
    where prev_year_end is not null
),
-- Final result with smoothly increasing daily volume
final_result as (
    select
        ds.date,
        ym.prev_end_volume + (datediff(day, ym.year_start, ds.date) * ym.daily_increment) as transfer_volume
    from date_spine ds
    join year_metrics ym on ds.date >= ym.year_start and ds.date <= ym.year_end
),
-- Get the last date and value from original calculations
last_data_point as (
    select max(date) as last_date
    from final_result
),
last_value as (
    select transfer_volume
    from final_result
    where date = (select last_date from last_data_point)
),
-- Extended date boundaries to include today
extended_date_boundaries as (
    select 
        (select max(date) + 1 from final_result) as min_date,
        to_date(sysdate()) as max_date
),
-- Create sequence for extrapolated date range
extrapolation_sequence as (
    select seq4() as num
    from table(generator(rowcount => 1e6))
    where seq4() <= (select datediff(day, min_date, max_date) from extended_date_boundaries)
),
-- Create date spine for extrapolated dates
extrapolated_spine as (
    select
        dateadd(day, s.num, d.min_date) as date
    from extended_date_boundaries d
    cross join extrapolation_sequence s
),
-- Create extrapolated values (forward-fill)
extrapolated_result as (
    select
        date,
        (select transfer_volume from last_value) as transfer_volume
    from extrapolated_spine
),
-- Combine original and extrapolated data
combined_result as (
    select date, transfer_volume from final_result
    union all
    select date, transfer_volume from extrapolated_result
)
, date_spine_final as (
    select date
    from {{ ref("dim_date_spine") }}
    where date between (select min(date) from equities_metrics) and to_date(sysdate())
)
-- Final output
select 
    cast(date_spine_final.date as date) as date
    , 'PYPL' as ticker
    , file_name
    , fiscal_quarter
    , fiscal_year
    , concat(fiscal_quarter, fiscal_year) as fiscal_period
    , 'paypal' as artemis_id
    , 'Financial Services' as category

    -- Equity Price Data
    , equity_data.price as price
    , equity_data.price * equities_metrics.outstanding_shares as mc
    , equity_data.volume as share_volume

    -- PayPal Transfer Volume
    , combined_result.transfer_volume

    -- Equities Data
    , equities_metrics.revenue as eq_revenue
    , equities_metrics.gross_profit as eq_gross_profit
    , equities_metrics.net_income as eq_net_income
    , equities_metrics.outstanding_shares as eq_outstanding_shares
    , equities_metrics.cash_and_cash_equivalents as eq_cash_and_cash_equivalents
    , coalesce(equities_metrics.long_term_debt, 0) + coalesce(equities_metrics.short_term_debt, 0) as eq_total_debt
    , mc + coalesce(eq_total_debt, 0) - coalesce(eq_cash_and_cash_equivalents, 0) as eq_ev

    -- Derived Metrics
    , (eq_revenue * 4) as eq_revenue_annualized
    , (eq_gross_profit * 4) as eq_gross_profit_annualized
    , (eq_net_income * 4) as eq_net_income_annualized
    , eq_ev / eq_revenue_annualized as eq_ev_to_sales
    , eq_ev / eq_gross_profit_annualized as eq_ev_to_gross_profit
    , eq_ev / eq_net_income_annualized as eq_ev_to_net_income
    , mc / eq_revenue_annualized as eq_price_to_sales
    , mc / eq_net_income_annualized as eq_price_to_earnings
    , annualized_growth_values.yoy_total_revenue_annualized_growth as eq_yoy_revenue_annualized_growth
    , annualized_growth_values.qoq_total_revenue_annualized_growth as eq_qoq_revenue_annualized_growth
    , eq_net_income / eq_outstanding_shares as eq_earnings_per_share
    , eq_gross_profit / eq_revenue as eq_gross_profit_margin
    , eq_net_income / eq_revenue as eq_net_income_margin

    -- Latest Multiples (from most recent filing)
    , pit_metrics.revenue * 4 as latest_revenue_annualized
    , pit_metrics.gross_profit * 4 as latest_gross_profit_annualized
    , pit_metrics.net_income * 4 as latest_net_income_annualized
    , pit_metrics.gross_profit / pit_metrics.revenue as latest_gross_profit_margin
    , pit_metrics.net_income / pit_metrics.revenue as latest_net_income_margin
    , equity_data.price * pit_metrics.outstanding_shares as latest_mc
    , latest_mc + (coalesce(pit_metrics.long_term_debt, 0) + coalesce(pit_metrics.short_term_debt, 0)) - pit_metrics.cash_and_cash_equivalents as latest_ev
    , latest_ev / (pit_metrics.revenue * 4) as latest_ev_to_sales
    , latest_ev / (pit_metrics.gross_profit * 4) as latest_ev_to_gross_profit
    , latest_ev / (pit_metrics.net_income * 4) as latest_ev_to_net_income
    , latest_mc / (pit_metrics.revenue * 4) as latest_price_to_sales
    , latest_mc / (pit_metrics.net_income * 4) as latest_price_to_earnings

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on

from date_spine_final
left join equities_metrics using(date)
cross join pit_metrics
left join equity_data using(date)
left join annualized_growth_values using(date)
left join combined_result using(date)
where true
{{ ez_metrics_incremental('date_spine_final.date', backfill_date) }}
and date_spine_final.date < to_date(sysdate())