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
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    equities_metrics as (
        select
            date
            , ecosystem_and_technology_fees
            , servicing_fees
            , interest_income
            , origination_fees
            , gain_on_sale_of_loans_net
            , gain_on_servicing_asset_net
            , other_revenue
            , total_revenue
            , net_loss_income
            , adjusted_ebitda
            , cash_and_cash_equivalents
            , long_term_debt
            , short_term_debt
            , outstanding_shares
            , weighted_average_ordinary_shares_outstanding_basic
            , weighted_average_ordinary_shares_outstanding_diluted
        from {{ ref("fact_figure_technologies_equities_data") }}
    )
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between (select min(date) from equities_metrics) and to_date(sysdate())
    )
    , annualized_growth_values as ({{ get_annualized_growth_values('fact_figure_technologies_equities_data', 'date', 'total_revenue') }})
    , equity_data as ({{get_equity_data_with_latest('FIGR')}})
select
    date_spine.date
    , 'figure_technologies' as app
    , 'Crypto Equities' as category

    -- Equity Price Data
    , equity_data.price as price
    , equity_data.price * equities_metrics.outstanding_shares as mc
    , equity_data.volume as share_volume

    , equities_metrics.ecosystem_and_technology_fees as ecosystem_and_technology_fees
    , equities_metrics.servicing_fees as servicing_fees
    , equities_metrics.interest_income as interest_income
    , equities_metrics.origination_fees as origination_fees
    , equities_metrics.gain_on_sale_of_loans_net as gain_on_sale_of_loans_net
    , equities_metrics.gain_on_servicing_asset_net as gain_on_servicing_asset_net
    , equities_metrics.other_revenue as other_revenue
    , equities_metrics.total_revenue as eq_revenue
    , equities_metrics.total_revenue as eq_gross_profit
    , equities_metrics.net_loss_income as eq_net_income
    , equities_metrics.adjusted_ebitda as eq_adjusted_ebitda
    , equities_metrics.cash_and_cash_equivalents as eq_cash_and_cash_equivalents
    , equities_metrics.long_term_debt + equities_metrics.short_term_debt as eq_total_debt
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
