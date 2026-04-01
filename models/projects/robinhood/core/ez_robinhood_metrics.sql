{{
    config(
        materialized="incremental",
        snowflake_warehouse="ROBINHOOD",
        database="robinhood",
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
    mints_burns as (
        select
            date,
            sum(net_shares_tokenized) as net_shares_tokenized,
            sum(tokenized_market_cap) as tokenized_market_cap,
            sum(tokenized_market_cap_net_change) as tokenized_market_cap_net_change,
            sum(mints_native - burns_native) as net_shares_added,
            sum((mints_native - burns_native) * price) as net_tokenization
        from {{ ref("fact_robinhood_mints_burns") }}
        group by 1
    )
    , number_of_tokens as (
        select
            date,
            count(distinct token) as num_of_tokens
        from {{ ref("fact_robinhood_mints_burns") }}
        where net_shares_tokenized > 0
        group by 1
    )
    , equities_metrics as (
        select
            date
            , file_name
            , fiscal_quarter
            , fiscal_year
            , concat(fiscal_quarter, fiscal_year) as fiscal_period
            , total_net_revenues as revenue
            , total_net_revenues - (brokerage_and_transaction + operations) as gross_profit
            , net_loss_income as net_income
            , adjusted_ebitda
            , ebitda
            , cash_and_cash_equivalents
            , short_term_debt
            , convertible_notes_non_current
            , assets_under_custody_auc
            , outstanding_shares
            , weighted_average_ordinary_shares_outstanding_basic
            , weighted_average_ordinary_shares_outstanding_diluted

            -- revenue breakdown
            , total_transaction_based_revenues
            , total_net_interest_revenues
            , total_other_revenues

            -- transaction-based revenue breakdown
            , options
            , equities
            , cryptocurrencies

            -- net interest revenue breakdown
            , interest_on_corporate_cash_and_investments
            , securities_lending
            , margin_interest
            , interest_on_segregated_cash_and_securities
            , other_interest_revenue
            , interest_expenses_related_to_credit_facilities
            , cash_sweep
            , credit_card_net

            -- gold subscribers
            , gold_subscribers_in_000
        from {{ ref("fact_robinhood_equities_metrics_all") }}
    )
    , volume_metrics as (
        select
            date
            , equities_volume
            , crypto_volume
            , options_volume
        from {{ ref("fact_robinhood_volume") }}
    )
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between (select min(date) from equities_metrics) and to_date(sysdate())
    )
    , pit_metrics as (
        select
            period_end_date as latest_filing_date
            , total_net_revenues as revenue
            , total_net_revenues - (brokerage_and_transaction + operations) as gross_profit
            , net_loss_income as net_income
            , adjusted_ebitda
            , ebitda
            , cash_and_cash_equivalents
            , short_term_debt
            , convertible_notes_non_current
            , assets_under_custody_auc
            , outstanding_shares
            , weighted_average_ordinary_shares_outstanding_basic
            , weighted_average_ordinary_shares_outstanding_diluted
        from {{ ref("fact_robinhood_equities_metrics_pit") }}
    )
    , annualized_growth_values as ({{ get_annualized_growth_values('fact_robinhood_equities_metrics_all', 'date', 'total_net_revenues') }})
    , equity_data as ({{get_equity_data_with_latest('HOOD')}})
select
    cast(date_spine.date as date) as date
    , file_name
    , fiscal_quarter
    , fiscal_year
    , concat(fiscal_quarter, fiscal_year) as fiscal_period
    , 'robinhood' as artemis_id
    , 'Financial Services' as category

    -- Equity Price Data
    , equity_data.price as price
    , equity_data.price * equities_metrics.outstanding_shares as mc
    , equity_data.volume as share_volume

    -- Tokenization Data
    , mints_burns.net_shares_tokenized
    , mints_burns.tokenized_market_cap
    , mints_burns.tokenized_market_cap_net_change
    , number_of_tokens.num_of_tokens as num_of_tokenized_companies
    , mints_burns.net_shares_added
    , case when date >= '2025-05-13' then coalesce(mints_burns.net_tokenization, 0) else null end as net_tokenization

    -- Equities Data
    , equities_metrics.revenue as eq_revenue
    , equities_metrics.gross_profit as eq_gross_profit
    , equities_metrics.net_income as eq_net_income
    , equities_metrics.adjusted_ebitda as eq_adjusted_ebitda
    , equities_metrics.ebitda as eq_ebitda
    , equities_metrics.assets_under_custody_auc as eq_auc
    , equities_metrics.outstanding_shares as eq_outstanding_shares
    , volume_metrics.equities_volume + volume_metrics.crypto_volume + volume_metrics.options_volume as eq_trading_volume
    , equities_metrics.cash_and_cash_equivalents as eq_cash_and_cash_equivalents
    , coalesce(equities_metrics.short_term_debt, 0) + coalesce(equities_metrics.convertible_notes_non_current, 0) as eq_total_debt
    , mc + coalesce(eq_total_debt, 0) - coalesce(eq_cash_and_cash_equivalents, 0) as eq_ev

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
    , annualized_growth_values.yoy_total_net_revenues_annualized_growth as eq_yoy_revenue_annualized_growth
    , annualized_growth_values.qoq_total_net_revenues_annualized_growth as eq_qoq_revenue_annualized_growth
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
    , latest_mc + (coalesce(pit_metrics.short_term_debt, 0) + coalesce(pit_metrics.convertible_notes_non_current, 0)) - pit_metrics.cash_and_cash_equivalents as latest_ev
    , latest_ev / (pit_metrics.revenue * 4) as latest_ev_to_sales
    , latest_ev / (pit_metrics.adjusted_ebitda * 4) as latest_ev_to_adjusted_ebitda
    , latest_ev / (pit_metrics.gross_profit * 4) as latest_ev_to_gross_profit
    , latest_ev / (pit_metrics.net_income * 4) as latest_ev_to_net_income
    , latest_mc / (pit_metrics.revenue * 4) as latest_price_to_sales
    , latest_mc / (pit_metrics.adjusted_ebitda * 4) as latest_price_to_adjusted_ebitda
    , latest_mc / (pit_metrics.net_income * 4) as latest_price_to_earnings

    -- Non-gaap metrics
    , equities_metrics.total_transaction_based_revenues as eq_transaction_revenue
    , equities_metrics.total_net_interest_revenues as eq_net_interest_revenue
    , equities_metrics.total_other_revenues as eq_other_revenue
    , volume_metrics.equities_volume as eq_equities_volume
    , volume_metrics.crypto_volume as eq_crypto_volume
    , volume_metrics.options_volume as eq_options_volume
    , equities_metrics.gold_subscribers_in_000 as eq_gold_subscribers
    , equities_metrics.interest_on_corporate_cash_and_investments as eq_interest_on_corporate_cash_and_investments
    , equities_metrics.securities_lending as eq_securities_lending
    , equities_metrics.margin_interest as eq_margin_interest
    , equities_metrics.interest_on_segregated_cash_and_securities as eq_interest_on_segregated_cash_and_securities
    , equities_metrics.other_interest_revenue as eq_other_interest_revenue
    , equities_metrics.interest_expenses_related_to_credit_facilities as eq_interest_expenses_related_to_credit_facilities
    , equities_metrics.cash_sweep as eq_cash_sweep
    , equities_metrics.credit_card_net as eq_credit_card
    , equities_metrics.cryptocurrencies / volume_metrics.crypto_volume eq_crypto_take_rate
    , volume_metrics.options_volume / equities_metrics.options as eq_options_take_rate -- option fees per contract
    , equities_metrics.equities / volume_metrics.equities_volume eq_equities_take_rate

    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join mints_burns using(date)
left join number_of_tokens using(date)
left join equities_metrics using(date)
left join volume_metrics using(date)
cross join pit_metrics
left join equity_data using(date)
left join annualized_growth_values using(date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
