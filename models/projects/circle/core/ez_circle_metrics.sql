{{
    config(
        materialized="incremental",
        snowflake_warehouse="CIRCLE",
        database="circle",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    equities_metrics as (
        select
            date
            , total_revenue
            , total_distribution_transaction_and_other_costs
            , gross_profit
            , net_loss_income
            , adjusted_ebitda
            , cash_and_cash_equivalents
            , long_term_debt
            , short_term_debt
            , convertible_notes_non_current
            , convertible_debt_non_current
            , convertible_notes_current
            , outstanding_shares_class_a
            , outstanding_shares_class_b
            , outstanding_shares
            , weighted_average_ordinary_shares_outstanding_basic
            , weighted_average_ordinary_shares_outstanding_diluted
        from {{ ref("fact_circle_equities_data") }}
    )
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between (select min(date) from equities_metrics) and to_date(sysdate())
    )
    , annualized_growth_values as ({{ get_annualized_growth_values('fact_circle_equities_data', 'date', 'total_revenue') }})
    , equity_data as ({{get_equity_data_with_latest('CRCL')}})
select
    date_spine.date
    , 'circle' as app
    , 'Stablecoins' as category

    -- Equity Price Data
    , equity_data.price as price
    , equity_data.price * equities_metrics.outstanding_shares as mc
    , equity_data.volume as share_volume

    , equities_metrics.total_revenue as eq_revenue
    , equities_metrics.total_distribution_transaction_and_other_costs as eq_cost_of_revenue
    , equities_metrics.gross_profit as eq_gross_profit
    , equities_metrics.net_loss_income as eq_net_income
    , equities_metrics.adjusted_ebitda as eq_adjusted_ebitda
    , equities_metrics.cash_and_cash_equivalents as eq_cash_and_cash_equivalents
    , equities_metrics.long_term_debt + equities_metrics.short_term_debt + equities_metrics.convertible_notes_non_current + equities_metrics.convertible_debt_non_current + equities_metrics.convertible_notes_current as eq_total_debt
    , equities_metrics.outstanding_shares as eq_outstanding_shares
    , mc + eq_total_debt - eq_cash_and_cash_equivalents as eq_ev

    -- Derived Metrics
    , (eq_revenue * 4) as eq_revenue_annualized
    , (eq_adjusted_ebitda * 4) as eq_adjusted_ebitda_annualized
    , (eq_net_income * 4) as eq_net_income_annualized
    , eq_ev / eq_revenue as eq_ev_to_sales
    , eq_ev / eq_gross_profit as eq_ev_to_gross_profit
    , eq_ev / eq_adjusted_ebitda as eq_ev_to_adjusted_ebitda
    , eq_ev / eq_net_income as eq_ev_to_net_income
    , mc / eq_revenue as eq_price_to_sales
    , mc / eq_adjusted_ebitda as eq_price_to_adjusted_ebitda
    , mc / eq_net_income as eq_price_to_earnings
    , mc / eq_revenue_annualized as eq_price_to_sales_annualized
    , mc / eq_net_income_annualized as eq_price_to_earnings_annualized
    , annualized_growth_values.yoy_total_revenue_annualized_growth as eq_yoy_revenue_annualized_growth
    , annualized_growth_values.qoq_total_revenue_annualized_growth as eq_qoq_revenue_annualized_growth
    , eq_net_income / eq_outstanding_shares as eq_earnings_per_share

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join equities_metrics using(date)
left join equity_data using(date)
left join annualized_growth_values using(date)
where true 
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date < to_date(sysdate())
