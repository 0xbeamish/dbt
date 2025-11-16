{{
    config(
        materialized = 'incremental',
        database = 'robinhood',
        schema = 'core',
        snowflake_warehouse = 'ROBINHOOD',
        alias = 'ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH 
    mints_burns AS (
        SELECT
            date
            , SUM(net_shares_tokenized) AS net_shares_tokenized
            , SUM(tokenized_market_cap) AS tokenized_market_cap
            , SUM(tokenized_market_cap_net_change) AS tokenized_market_cap_net_change
            , SUM(mints_native - burns_native) AS net_shares_added
            , SUM((mints_native - burns_native) * price) AS net_tokenization  
        FROM {{ ref("fact_robinhood_mints_burns") }}
        GROUP BY 1
    )
    , number_of_tokens AS (
        SELECT
            date
            , COUNT(DISTINCT token) AS num_of_tokens
        FROM {{ ref("fact_robinhood_mints_burns") }}
        WHERE net_shares_tokenized > 0
        GROUP BY 1
    )
    , equities_data as (
        select
            date
            , revenue
            , gross_profit
            , net_income
            , adjusted_ebitda
            , ebitda
            , cash_and_cash_equivalents
            , long_term_debt
            , short_term_debt
            , convertible_notes_non_current
            , convertible_debt_non_current
            , convertible_notes_current
            , volume
            , assets_under_custody_auc
            , shares_outstanding_class_a
            , shares_outstanding_class_b
            , outstanding_shares
            , weighted_average_ordinary_shares_outstanding_basic
            , weighted_average_ordinary_shares_outstanding_diluted
        from {{ ref("fact_robinhood_equities_data") }}
    )
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between (select min(date) from equities_data) and to_date(sysdate())
    )
    , annualized_growth_values as ({{ get_annualized_growth_values('fact_robinhood_equities_data', 'date', 'revenue') }})
    , equity_data as ({{get_equity_data_with_latest('HOOD')}})
SELECT 
    cast(ds.date as date) as date
    , 'robinhood' as artemis_id

    -- Equity Price Data
    , equity_data.price as price
    , equity_data.price * ed.outstanding_shares as mc
    , equity_data.volume as share_volume

    -- Tokenized Data
    , mb.net_shares_tokenized
    , mb.tokenized_market_cap
    , mb.tokenized_market_cap_net_change
    , nt.num_of_tokens AS num_of_tokenized_companies
    , mb.net_shares_added
    , CASE WHEN date >= '2025-05-13' THEN COALESCE(mb.net_tokenization, 0) ELSE NULL END AS net_tokenization

    -- Equities Data
    , ed.revenue as eq_revenue
    , ed.gross_profit as eq_gross_profit
    , ed.net_income as eq_net_income
    , ed.adjusted_ebitda as eq_adjusted_ebitda
    , ed.ebitda as eq_ebitda
    , ed.assets_under_custody_auc as eq_auc
    , ed.outstanding_shares as eq_outstanding_shares
    , ed.volume as eq_trading_volume
    , ed.short_term_debt + ed.long_term_debt + ed.convertible_notes_non_current + ed.convertible_debt_non_current + ed.convertible_notes_current as eq_total_debt
    , ed.cash_and_cash_equivalents as eq_cash_and_cash_equivalents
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
    , annualized_growth_values.yoy_revenue_annualized_growth as eq_yoy_revenue_annualized_growth
    , annualized_growth_values.qoq_revenue_annualized_growth as eq_qoq_revenue_annualized_growth
    , eq_net_income / eq_outstanding_shares as eq_earnings_per_share

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine ds
left join mints_burns mb using (date)
left join number_of_tokens nt using (date)
left join equities_data ed using (date)
left join equity_data using (date)
left join annualized_growth_values using(date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())