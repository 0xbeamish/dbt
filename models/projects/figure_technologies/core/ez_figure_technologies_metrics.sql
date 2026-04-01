{{
    config(
        materialized="incremental",
        snowflake_warehouse="FIGURE_TECHNOLOGIES",
        database="figure_technologies",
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
            , net_loss_income as net_income
            , adjusted_ebitda
            , cash_and_cash_equivalents
            , long_term_debt
            , short_term_debt
            , outstanding_shares
            , weighted_average_ordinary_shares_outstanding_basic
            , weighted_average_ordinary_shares_outstanding_diluted
        from {{ ref("fact_figure_technologies_equities_metrics_all") }}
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
            , total_revenue as gross_profit
            , net_loss_income as net_income
            , adjusted_ebitda
            , cash_and_cash_equivalents
            , long_term_debt
            , short_term_debt
            , outstanding_shares
            , weighted_average_ordinary_shares_outstanding_basic
            , weighted_average_ordinary_shares_outstanding_diluted
        from {{ ref("fact_figure_technologies_equities_metrics_pit") }}
    )
    , annualized_growth_values as ({{ get_annualized_growth_values('fact_figure_technologies_equities_metrics_all', 'date', 'total_revenue') }})
    , equity_data as ({{get_equity_data_with_latest('FIGR')}})
    , loan_metrics as (
        select
            date
            , daily_disbursements_usd
            , daily_loan_net_change_usd
        from {{ ref('fact_figure_loan_disbursements') }}
    )
    , trading_metrics as (
        select
            date
            , active_markets_count
            , trading_volume_usd
        from {{ ref('fact_figure_exchange_trading') }}
    )
select
    cast(date_spine.date as date) as date
    , file_name
    , fiscal_quarter
    , fiscal_year
    , concat(fiscal_quarter, fiscal_year) as fiscal_period
    , 'figure_technologies' as artemis_id
    , 'Financial Services' as category

    -- Equity Price Data
    , equity_data.price as price
    , equity_data.price * equities_metrics.outstanding_shares as mc
    , equity_data.volume as share_volume

    -- Equities Data
    , equities_metrics.revenue as eq_revenue
    , equities_metrics.revenue as eq_gross_profit
    , equities_metrics.net_income as eq_net_income
    , equities_metrics.adjusted_ebitda as eq_adjusted_ebitda
    , equities_metrics.outstanding_shares as eq_outstanding_shares
    , equities_metrics.cash_and_cash_equivalents as eq_cash_and_cash_equivalents
    , coalesce(equities_metrics.long_term_debt, 0) + coalesce(equities_metrics.short_term_debt, 0) as eq_total_debt
    , mc + coalesce(eq_total_debt, 0) - coalesce(eq_cash_and_cash_equivalents, 0) as eq_ev

    -- Derived Metrics
    , (eq_revenue * 4) as eq_revenue_annualized
    , (eq_gross_profit * 4) as eq_gross_profit_annualized
    , (eq_adjusted_ebitda * 4) as eq_adjusted_ebitda_annualized
    , (eq_net_income * 4) as eq_net_income_annualized
    , eq_ev / eq_revenue_annualized as eq_ev_to_sales
    , eq_ev / eq_gross_profit_annualized as eq_ev_to_gross_profit
    , eq_ev / eq_adjusted_ebitda_annualized as eq_ev_to_adjusted_ebitda
    , eq_ev / eq_net_income_annualized as eq_ev_to_net_income
    , mc / eq_revenue_annualized as eq_price_to_sales
    , mc / eq_adjusted_ebitda_annualized as eq_price_to_adjusted_ebitda
    , mc / eq_net_income_annualized as eq_price_to_earnings
    , annualized_growth_values.yoy_total_revenue_annualized_growth as eq_yoy_revenue_annualized_growth
    , annualized_growth_values.qoq_total_revenue_annualized_growth as eq_qoq_revenue_annualized_growth
    , eq_net_income / eq_outstanding_shares as eq_earnings_per_share
    , eq_gross_profit / eq_revenue as eq_gross_profit_margin
    , eq_adjusted_ebitda / eq_revenue as eq_adjusted_ebitda_margin
    , eq_net_income / eq_revenue as eq_net_income_margin

    -- Latest Multiples (from most recent filing)
    , pit_metrics.revenue * 4 as latest_revenue_annualized
    , pit_metrics.adjusted_ebitda * 4 as latest_adjusted_ebitda_annualized
    , pit_metrics.gross_profit * 4 as latest_gross_profit_annualized
    , pit_metrics.net_income * 4 as latest_net_income_annualized
    , pit_metrics.gross_profit / pit_metrics.revenue as latest_gross_profit_margin
    , pit_metrics.adjusted_ebitda / pit_metrics.revenue as latest_adjusted_ebitda_margin
    , pit_metrics.net_income / pit_metrics.revenue as latest_net_income_margin
    , equity_data.price * pit_metrics.outstanding_shares as latest_mc
    , latest_mc + (coalesce(pit_metrics.long_term_debt, 0) + coalesce(pit_metrics.short_term_debt, 0)) - pit_metrics.cash_and_cash_equivalents as latest_ev
    , latest_ev / (pit_metrics.revenue * 4) as latest_ev_to_sales
    , latest_ev / (pit_metrics.revenue * 4) as latest_ev_to_gross_profit
    , latest_ev / (pit_metrics.adjusted_ebitda * 4) as latest_ev_to_adjusted_ebitda
    , latest_ev / (pit_metrics.net_income * 4) as latest_ev_to_net_income
    , latest_mc / (pit_metrics.revenue * 4) as latest_price_to_sales
    , latest_mc / (pit_metrics.gross_profit * 4) as latest_price_to_gross_profit
    , latest_mc / (pit_metrics.adjusted_ebitda * 4) as latest_price_to_adjusted_ebitda
    , latest_mc / (pit_metrics.net_income * 4) as latest_price_to_earnings

    -- Loan Product Metrics
    , loan_metrics.daily_disbursements_usd as loan_disbursements

    -- Exchange Trading Metrics
    , trading_metrics.active_markets_count as exchange_active_markets
    , trading_metrics.trading_volume_usd as exchange_trading_volume

    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join equities_metrics using(date)
left join loan_metrics using(date)
left join trading_metrics using(date)
cross join pit_metrics
left join equity_data using(date)
left join annualized_growth_values using(date)
where true 
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
