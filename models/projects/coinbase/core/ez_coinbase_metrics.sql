{{
    config(
        materialized="incremental",
        snowflake_warehouse="COINBASE",
        database="coinbase",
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
    staked_eth_metrics as (
        select
            date,
            sum(num_staked_eth) as num_staked_eth,
            sum(amount_staked_usd) as amount_staked_usd,
            sum(num_staked_eth_net_change) as num_staked_eth_net_change,
            sum(amount_staked_usd_net_change) as amount_staked_usd_net_change
        from {{ ref('fact_coinbase_staked_eth_count_with_usd_and_change') }}
        GROUP BY 1
    )
    , cex_metrics as (
        {{ get_cex_metrics("coinbase") }}
    )
    , perp_metrics as (
        {{ get_cex_futures_metrics("coinbase") }}
    )
    , oi_metrics as (
        {{ get_cex_futures_oi_metrics("coinbase") }}
    )
    , equities_metrics as (
        select
            date
            , file_name
            , fiscal_quarter
            , fiscal_year
            , concat(fiscal_quarter, fiscal_year) as fiscal_period
            , net_revenue + other_revenue as revenue
            , (net_revenue + other_revenue) - transaction_expense as gross_profit
            , net_loss_income
            , adjusted_ebitda
            , adjusted_net_income
            , cash_and_cash_equivalents
            , long_term_debt
            , short_term_debt
            , convertible_notes_non_current
            , crypto_asset_borrowings_current
            , outstanding_shares_class_a
            , outstanding_shares_class_b
            , outstanding_shares
            , weighted_average_ordinary_shares_outstanding_basic
            , weighted_average_ordinary_shares_outstanding_diluted
        from {{ ref("fact_coinbase_equities_metrics_all") }}
    )
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between (select min(date) from equities_metrics) and to_date(sysdate())
    )
    , pit_metrics as (
        select
            period_end_date as latest_filing_date
            , net_revenue + other_revenue as revenue
            , (net_revenue + other_revenue) - transaction_expense as gross_profit
            , net_loss_income as net_income
            , adjusted_ebitda
            , adjusted_net_income
            , cash_and_cash_equivalents
            , long_term_debt
            , short_term_debt
            , convertible_notes_non_current
            , crypto_asset_borrowings_current
            , outstanding_shares_class_a
            , outstanding_shares_class_b
            , outstanding_shares
            , weighted_average_ordinary_shares_outstanding_basic
            , weighted_average_ordinary_shares_outstanding_diluted
        from {{ ref("fact_coinbase_equities_metrics_pit") }}
    )
    , annualized_growth_values as ({{ get_annualized_growth_values('fact_coinbase_equities_metrics_all', 'date', 'total_net_revenue') }})
    , equity_data as ({{get_equity_data_with_latest('COIN')}})
    , coinbase_seed_metrics as (
        select
            date
            , consumer_trading_volume
            , institutional_trading_volume
            , consumer_revenue
            , institutional_revenue
            , market_cap_on_coinbase
            , market_cap_off_platform
            , percentage_of_mc_on_platform
            , total_market_cap
            , usdc_on_platform_m
            , usdc_off_platform_m
            , total_usdc
            , coinbase_stablecoin_revenue
            , coinbase_stablecoin_percentage
        from {{ ref("fact_coinbase_seed_metrics") }}
    )
    , total_economic_activity as (
        select
            date
            , total_economic_activity
        from {{ ref("ez_base_metrics") }}
    )
    , spot_txns as (
        {{ get_cex_spot_trades("coinbase") }}
    )
select
    date_spine.date as date
    , file_name
    , fiscal_quarter
    , fiscal_year
    , concat(fiscal_quarter, fiscal_year) as fiscal_period
    , 'coinbase' as artemis_id
    , 'DeFi' as category

    -- Equity Price Data
    , equity_data.price * equities_metrics.outstanding_shares as mc
    , equity_data.volume as share_volume

    , staked_eth_metrics.num_staked_eth
    , staked_eth_metrics.amount_staked_usd
    , staked_eth_metrics.num_staked_eth_net_change
    , staked_eth_metrics.amount_staked_usd_net_change
    -- Standardized Metrics
    , staked_eth_metrics.num_staked_eth as lst_tvl_native
    , staked_eth_metrics.amount_staked_usd as lst_tvl
    , staked_eth_metrics.num_staked_eth_net_change as lst_tvl_native_net_change
    , staked_eth_metrics.amount_staked_usd_net_change as lst_tvl_net_change

    -- Equities Data
    , equities_metrics.revenue as eq_revenue
    , equities_metrics.gross_profit as eq_gross_profit
    , equities_metrics.net_loss_income as eq_net_income
    , equities_metrics.adjusted_ebitda as eq_adjusted_ebitda
    , equities_metrics.adjusted_net_income as eq_net_income_adjusted
    , equities_metrics.cash_and_cash_equivalents as eq_cash_and_cash_equivalents
    , coalesce(equities_metrics.long_term_debt, 0) + coalesce(equities_metrics.short_term_debt, 0) + coalesce(equities_metrics.convertible_notes_non_current, 0) + coalesce(equities_metrics.crypto_asset_borrowings_current, 0) as eq_total_debt
    , equities_metrics.outstanding_shares as eq_outstanding_shares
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
    , annualized_growth_values.yoy_total_net_revenue_annualized_growth as eq_yoy_revenue_annualized_growth
    , annualized_growth_values.qoq_total_net_revenue_annualized_growth as eq_qoq_revenue_annualized_growth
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
    , latest_mc + coalesce(pit_metrics.long_term_debt,0) + coalesce(pit_metrics.short_term_debt,0) + coalesce(pit_metrics.convertible_notes_non_current,0) + coalesce(pit_metrics.crypto_asset_borrowings_current,0) - coalesce(pit_metrics.cash_and_cash_equivalents,0) as latest_ev
    , latest_ev / (pit_metrics.revenue * 4) as latest_ev_to_sales
    , latest_ev / (pit_metrics.adjusted_ebitda * 4) as latest_ev_to_adjusted_ebitda
    , latest_ev / (pit_metrics.gross_profit * 4) as latest_ev_to_gross_profit
    , latest_ev / (pit_metrics.net_income * 4) as latest_ev_to_net_income
    , latest_mc / (pit_metrics.revenue * 4) as latest_price_to_sales
    , latest_mc / (pit_metrics.adjusted_ebitda * 4) as latest_price_to_adjusted_ebitda
    , latest_mc / (pit_metrics.net_income * 4) as latest_price_to_earnings

    -- CEX Metrics
    , cex_metrics.spot_volume
    , perp_metrics.perp_volume
    , oi_metrics.open_interest
    , spot_txns.trade_count as spot_txns

    -- Non-GAAP Metrics
    , coinbase_seed_metrics.consumer_trading_volume as eq_consumer_volume
    , coinbase_seed_metrics.institutional_trading_volume as eq_institutional_volume
    , coinbase_seed_metrics.consumer_revenue as eq_consumer_revenue
    , coinbase_seed_metrics.institutional_revenue as eq_institutional_revenue
    , eq_consumer_revenue / eq_consumer_volume as eq_consumer_take_rate
    , eq_institutional_revenue / eq_institutional_volume as eq_institutional_take_rate
    , (eq_consumer_revenue + eq_institutional_revenue) / (eq_consumer_volume + eq_institutional_volume) as eq_crypto_take_rate
    , coinbase_seed_metrics.market_cap_on_coinbase as eq_market_cap_on_coinbase
    , coinbase_seed_metrics.market_cap_off_platform as eq_market_cap_off_platform
    , coinbase_seed_metrics.total_market_cap as eq_total_market_cap
    , coinbase_seed_metrics.usdc_on_platform_m as eq_usdc_on_platform
    , coinbase_seed_metrics.usdc_off_platform_m as eq_usdc_off_platform
    , coinbase_seed_metrics.total_usdc as eq_total_usdc
    , coinbase_seed_metrics.coinbase_stablecoin_revenue as eq_stablecoin_revenue
    , coinbase_seed_metrics.percentage_of_mc_on_platform as eq_percentage_of_mc_on_platform
    , coinbase_seed_metrics.coinbase_stablecoin_percentage as eq_stablecoin_percentage
    , total_economic_activity.total_economic_activity as total_economic_activity
    
    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join staked_eth_metrics using(date)
full join cex_metrics using(date)
full join perp_metrics using(date)
full join oi_metrics using(date)
left join equities_metrics using(date)
cross join pit_metrics
left join equity_data using(date)
left join annualized_growth_values using(date)
left join coinbase_seed_metrics using(date)
left join total_economic_activity using(date)
left join spot_txns using(date)
where true 
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
