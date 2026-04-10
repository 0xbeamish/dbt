{{
    config(
        materialized="incremental",
        snowflake_warehouse="SOFI",
        database="sofi",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="equities_ez_metrics",
        tags=["equities_ez_metrics", "ai_agent_enabled", "production"],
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
            , total_net_revenue
            , cost_of_operations
            , total_net_revenue - cost_of_operations as gross_profit
            , net_loss_income
            , adjusted_ebitda
            , cash_and_cash_equivalents
            , long_term_debt
            , other_debt
            , outstanding_shares
            , weighted_average_ordinary_shares_outstanding_basic
            , weighted_average_ordinary_shares_outstanding_diluted
        from {{ ref("fact_sofi_equities_metrics_all") }}
    )
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between (select min(date) from equities_metrics) and to_date(sysdate())
    )
    , pit_metrics as (
        select
            total_net_revenue as revenue
            , cost_of_operations
            , total_net_revenue - cost_of_operations as gross_profit
            , net_loss_income as net_income
            , adjusted_ebitda
            , cash_and_cash_equivalents
            , long_term_debt
            , other_debt
            , outstanding_shares
            , weighted_average_ordinary_shares_outstanding_basic
            , weighted_average_ordinary_shares_outstanding_diluted
        from {{ ref("fact_sofi_equities_metrics_pit") }}
    )
    , annualized_growth_values as ({{ get_annualized_growth_values('fact_sofi_equities_metrics_all', 'date', 'total_net_revenue') }})
    , equity_data as ({{get_equity_data_with_latest('SOFI')}})
    , stablecoin_supply_data as (
        select date, stablecoin_total_supply
        from {{ ref("fact_sofi_stablecoin_supply") }}
    )
select
    date_spine.date
    , file_name
    , fiscal_quarter
    , fiscal_year
    , fiscal_period
    , 'sofi' as app
    , 'Financial Services' as category

    -- Equity Price Data
    , equity_data.price as price
    , equity_data.price * equities_metrics.outstanding_shares as mc
    , equity_data.volume as share_volume

    , equities_metrics.total_net_revenue as eq_revenue
    , equities_metrics.cost_of_operations as eq_cost_of_revenue
    , equities_metrics.gross_profit as eq_gross_profit
    , equities_metrics.net_loss_income as eq_net_income
    , equities_metrics.adjusted_ebitda as eq_adjusted_ebitda
    , equities_metrics.cash_and_cash_equivalents as eq_cash_and_cash_equivalents
    , equities_metrics.long_term_debt + equities_metrics.other_debt as eq_total_debt
    , equities_metrics.outstanding_shares as eq_outstanding_shares
    , mc + eq_total_debt - eq_cash_and_cash_equivalents as eq_ev

    -- Derived Metrics
    , (eq_revenue * 4) as eq_revenue_annualized
    , (eq_adjusted_ebitda * 4) as eq_adjusted_ebitda_annualized
    , (eq_gross_profit * 4) as eq_gross_profit_annualized
    , (eq_net_income * 4) as eq_net_income_annualized
    , eq_ev / eq_revenue_annualized as eq_ev_to_sales
    , eq_ev / eq_gross_profit_annualized as eq_ev_to_gross_profit
    , eq_ev / eq_adjusted_ebitda_annualized as eq_ev_to_adjusted_ebitda
    , eq_ev / eq_net_income_annualized as eq_ev_to_net_income
    , mc / eq_revenue_annualized as eq_price_to_sales
    , mc / eq_adjusted_ebitda_annualized as eq_price_to_adjusted_ebitda
    , mc / eq_net_income_annualized as eq_price_to_earnings
    , annualized_growth_values.yoy_total_net_revenue_annualized_growth as eq_yoy_revenue_annualized_growth
    , annualized_growth_values.qoq_total_net_revenue_annualized_growth as eq_qoq_revenue_annualized_growth
    , eq_net_income / eq_outstanding_shares as eq_earnings_per_share
    , eq_gross_profit / eq_revenue as eq_gross_profit_margin
    , eq_adjusted_ebitda / eq_revenue as eq_adjusted_ebitda_margin
    , eq_net_income / eq_revenue as eq_net_income_margin

    -- Latest Multiples (using most recent filing across all dates)
    , pit_metrics.revenue * 4 as latest_revenue_annualized
    , pit_metrics.adjusted_ebitda * 4 as latest_adjusted_ebitda_annualized
    , pit_metrics.gross_profit * 4 as latest_gross_profit_annualized
    , pit_metrics.net_income * 4 as latest_net_income_annualized
    , pit_metrics.gross_profit / pit_metrics.revenue as latest_gross_profit_margin
    , pit_metrics.adjusted_ebitda / pit_metrics.revenue as latest_adjusted_ebitda_margin
    , pit_metrics.net_income / pit_metrics.revenue as latest_net_income_margin
    , (mc + (pit_metrics.long_term_debt + pit_metrics.other_debt) - pit_metrics.cash_and_cash_equivalents) as latest_ev
    , latest_ev / latest_revenue_annualized as latest_ev_to_sales
    , latest_ev / latest_gross_profit_annualized as latest_ev_to_gross_profit
    , latest_ev / latest_adjusted_ebitda_annualized as latest_ev_to_adjusted_ebitda
    , latest_ev / latest_net_income_annualized as latest_ev_to_net_income
    , mc / latest_revenue_annualized as latest_price_to_sales
    , mc / latest_adjusted_ebitda_annualized as latest_price_to_adjusted_ebitda
    , mc / latest_net_income_annualized as latest_price_to_earnings
    , pit_metrics.net_income / pit_metrics.outstanding_shares as latest_earnings_per_share

    -- Stablecoin Metrics
    , stablecoin_supply_data.stablecoin_total_supply

    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join equities_metrics using(date)
cross join pit_metrics
left join equity_data using(date)
left join annualized_growth_values using(date)
left join stablecoin_supply_data using(date)
where date < to_date(sysdate())
