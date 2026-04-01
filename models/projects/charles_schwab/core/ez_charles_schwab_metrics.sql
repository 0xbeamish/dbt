{{
    config(
        materialized="incremental",
        snowflake_warehouse="CHARLES_SCHWAB",
        database="charles_schwab",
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
            , total_revenue as revenue
            , revenue - communications as gross_profit
            , net_loss_income as net_income
            , long_term_debt
            , other_short_term_borrowings
            , cash_and_cash_equivalents
            , total_outstanding_shares as outstanding_shares
            , weighted_average_ordinary_shares_outstanding_basic
            , weighted_average_ordinary_shares_outstanding_diluted
        from {{ ref("fact_charles_schwab_equities_metrics_all") }}
    )
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between (select min(date) from equities_metrics) and to_date(sysdate())
    )
    , pit_metrics as (
        select
            period_end_date as latest_filing_date
            , total_revenue as revenue
            , revenue - communications as gross_profit
            , net_loss_income as net_income
            , long_term_debt
            , other_short_term_borrowings
            , cash_and_cash_equivalents
            , total_outstanding_shares as outstanding_shares
            , weighted_average_ordinary_shares_outstanding_basic
            , weighted_average_ordinary_shares_outstanding_diluted
        from {{ ref("fact_charles_schwab_equities_metrics_pit") }}
    )
    , annualized_growth_values as ({{ get_annualized_growth_values('fact_charles_schwab_equities_metrics_all', 'date', 'total_revenue') }})
    , equity_data as ({{get_equity_data_with_latest('SCHW')}})
select
    cast(date_spine.date as date) as date
    , 'SCHW' as ticker
    , file_name
    , fiscal_quarter
    , fiscal_year
    , concat(fiscal_quarter, fiscal_year) as fiscal_period
    , 'charles_schwab' as artemis_id
    , 'Financial Services' as category

    -- Equity Price Data
    , equity_data.price as price
    , equity_data.price * equities_metrics.outstanding_shares as mc
    , equity_data.volume as share_volume

    -- Equities Data
    , equities_metrics.revenue as eq_revenue
    , equities_metrics.gross_profit as eq_gross_profit
    , equities_metrics.net_income as eq_net_income
    , equities_metrics.outstanding_shares as eq_outstanding_shares
    , equities_metrics.cash_and_cash_equivalents as eq_cash_and_cash_equivalents
    , (equities_metrics.long_term_debt + equities_metrics.other_short_term_borrowings) as eq_total_debt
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
    , latest_mc + pit_metrics.long_term_debt + pit_metrics.other_short_term_borrowings - pit_metrics.cash_and_cash_equivalents as latest_ev
    , latest_ev / (pit_metrics.revenue * 4) as latest_ev_to_sales
    , latest_ev / (pit_metrics.gross_profit * 4) as latest_ev_to_gross_profit
    , latest_ev / (pit_metrics.net_income * 4) as latest_ev_to_net_income
    , latest_mc / (pit_metrics.revenue * 4) as latest_price_to_sales
    , latest_mc / (pit_metrics.net_income * 4) as latest_price_to_earnings

    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on

from date_spine
left join equities_metrics using(date)
cross join pit_metrics
left join equity_data using(date)
left join annualized_growth_values using(date)
where true 
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
