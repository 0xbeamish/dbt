{{
    config(
        materialized="incremental",
        snowflake_warehouse="MONAD",
        database="monad",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date < to_date(sysdate())
            AND date >= (SELECT MIN(raw_date) FROM {{ ref("fact_monad_transactions_v2") }})
    )
    , fundamental_data AS ({{ get_fundamental_data_for_chain("monad", "v2") }})
    , rolling_metrics AS ({{ get_rolling_active_address_metrics("monad") }})
    , stablecoin_data AS ({{ get_stablecoin_metrics_by_chain("monad", backfill_date) }})
    , revenue_data AS (
        SELECT
            date
            , base_fees_native
            , priority_fees_native
        FROM {{ ref("fact_monad_revenue") }}
    )
    , market_data AS ({{ get_coingecko_metrics("monad") }})
    , chain_tvl AS ({{ get_artemis_tvl_for_chain("monad") }})

SELECT 
    date_spine.date
    , 'monad' AS artemis_id

    --Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- TVL Data
    , chain_tvl.chain_tvl
    , chain_tvl.chain_tvl AS tvl

    -- Usage Data
    , fundamental_data.dau AS chain_dau
    , rolling_metrics.wau AS chain_wau
    , rolling_metrics.mau AS chain_mau
    , fundamental_data.dau AS dau
    , fundamental_data.txns AS chain_txns
    , fundamental_data.txns AS txns
    , fundamental_data.returning_users
    , fundamental_data.new_users
    , fundamental_data.sybil_users
    , fundamental_data.non_sybil_users
    , fundamental_data.low_sleep_users
    , fundamental_data.high_sleep_users
    , fundamental_data.dau_over_100 AS dau_over_100_balance

    -- Stablecoin Data
    , stablecoin_data.stablecoin_transfer_volume 
    , stablecoin_data.stablecoin_total_supply 
    , stablecoin_data.stablecoin_txns
    , stablecoin_data.stablecoin_dau
    , stablecoin_data.artemis_stablecoin_transfer_volume
    , stablecoin_data.artemis_stablecoin_txns
    , stablecoin_data.artemis_stablecoin_dau
    , stablecoin_data.p2p_stablecoin_transfer_volume
    , stablecoin_data.p2p_stablecoin_txns
    , stablecoin_data.p2p_stablecoin_dau
    , stablecoin_data.stablecoin_tokenholder_count
    , stablecoin_data.p2p_stablecoin_tokenholder_count
    , stablecoin_data.p2p_stablecoin_total_supply

    -- Fee Data
    , fundamental_data.fees_native                                                                              
    , fundamental_data.fees_native * market_data.price AS fees
    , fundamental_data.avg_txn_fee AS chain_avg_txn_fee
    , fundamental_data.median_txn_fee AS chain_median_txn_fee

    -- Financial Statements
    , fundamental_data.fees_native * market_data.price AS revenue
    , revenue_data.base_fees_native * market_data.price AS passive_revenue
    , revenue_data.priority_fees_native * market_data.price AS active_revenue
    , fundamental_data.fees_native AS revenue_native

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- Timestamp Columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN fundamental_data USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN rolling_metrics USING (date)
LEFT JOIN stablecoin_data USING (date)
LEFT JOIN revenue_data USING (date)
LEFT JOIN chain_tvl USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(SYSDATE())
