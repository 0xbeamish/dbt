-- depends_on {{ ref("fact_bsc_transactions_v2") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="BSC_SM",
        database="bsc",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2020-08-29' AND date < TO_DATE(SYSDATE())
    )
    , fundamental_data AS ({{ get_fundamental_data_for_chain("bsc", "v2") }})
    , market_data AS ({{ get_coingecko_metrics("binancecoin") }})
    , defillama_data AS ({{ get_defillama_metrics("bsc") }})
    , stablecoin_data AS ({{ get_stablecoin_metrics_by_chain("bsc", backfill_date) }})
    , github_data AS ({{ get_github_metrics("Binance Smart Chain") }})
    , contract_data AS ({{ get_contract_metrics("bsc") }})
    , nft_metrics AS ({{ get_nft_metrics("bsc") }})
    , rolling_metrics AS ({{ get_rolling_active_address_metrics("bsc") }})
    , bsc_dex_volumes AS (
        SELECT date, daily_volume AS dex_volumes, daily_volume_adjusted AS adjusted_dex_volumes
        FROM {{ ref("fact_binance_daily_dex_volumes") }}
    )
    , staked_eth_metrics AS (
        SELECT
            date
            , SUM(num_staked_eth) AS num_staked_eth
            , SUM(amount_staked_usd) AS amount_staked_usd
            , SUM(num_staked_eth_net_change) AS num_staked_eth_net_change
            , SUM(amount_staked_usd_net_change) AS amount_staked_usd_net_change
        FROM {{ ref('fact_binance_staked_eth_count_with_usd_and_change') }}
        GROUP BY 1
    )
    , supply_data AS (
        SELECT
            date
            , daily_burned as burned_tokens
            , max_supply_native
            , total_supply_native
            , outstanding_supply_native
            , circulating_supply_native
        FROM {{ ref("fact_bsc_supply_data") }}
    )
    , burns_supply_data AS (
        SELECT
            date
            , daily_burned AS burns_native
        FROM {{ ref("fact_bsc_supply_data") }}
    )
    , burns AS (
        SELECT 
            DATE(block_timestamp) AS date
            , SUM(amount) AS burns_native
            , SUM(COALESCE(amount_usd, 0)) AS burns
        FROM {{ source("BSC_FLIPSIDE", "ez_native_transfers") }}
        WHERE LOWER(to_address) = LOWER('0x000000000000000000000000000000000000dEaD')
        GROUP BY 1
    )
    , protocol_datahub_data AS (
        SELECT
            date,
            sum(lending_deposits) as lending_deposits,
            sum(lending_loans) as lending_loans,
        FROM {{ ref("fact_protocol_datahub_by_chain_gold") }}
        WHERE chain = 'bsc'
        GROUP BY 1
    )
SELECT
    date_spine.date
    , 'bsc' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , fundamental_data.dau AS chain_dau
    , fundamental_data.dau
    , rolling_metrics.wau AS chain_wau
    , rolling_metrics.mau AS chain_mau
    , fundamental_data.txns AS chain_txns
    , fundamental_data.txns
    , defillama_data.tvl AS chain_tvl
    , defillama_data.tvl 
    , nft_metrics.nft_trading_volume AS chain_nft_trading_volume
    , bsc_dex_volumes.dex_volumes AS chain_spot_volume
    , bsc_dex_volumes.adjusted_dex_volumes AS chain_spot_volume_adjusted
    , staked_eth_metrics.num_staked_eth as lst_tvl_native
    , staked_eth_metrics.amount_staked_usd as lst_tvl
    , staked_eth_metrics.num_staked_eth_net_change as lst_tvl_native_net_change
    , staked_eth_metrics.amount_staked_usd_net_change as lst_tvl_net_change

    -- Fee Data
    , fundamental_data.fees_native
    , fundamental_data.fees
    , fundamental_data.fees as chain_fees
    , fundamental_data.median_txn_fee as chain_median_txn_fee
    , fundamental_data.fees / fundamental_data.txns AS chain_avg_txn_fee
    , fundamental_data.fees * .1 AS burned_fee_allocation

    -- Supply Data
    , supply_data.max_supply_native
    , supply_data.total_supply_native
    , supply_data.outstanding_supply_native
    , supply_data.circulating_supply_native

    -- Financial Statements
    , fundamental_data.fees * .1 AS passive_revenue
    , fundamental_data.fees * .9 AS active_revenue
    , fundamental_data.fees AS revenue
    , revenue AS earnings

    -- Developer metrics
    , github_data.weekly_commits_core_ecosystem
    , github_data.weekly_commits_sub_ecosystem
    , github_data.weekly_developers_core_ecosystem
    , github_data.weekly_developers_sub_ecosystem
    , contract_data.weekly_contracts_deployed
    , contract_data.weekly_contract_deployers

    -- Stablecoin metrics
    , stablecoin_data.stablecoin_total_supply
    , stablecoin_data.stablecoin_txns
    , stablecoin_data.stablecoin_dau
    , stablecoin_data.stablecoin_transfer_volume
    , stablecoin_data.stablecoin_tokenholder_count
    , stablecoin_data.artemis_stablecoin_txns
    , stablecoin_data.artemis_stablecoin_dau
    , stablecoin_data.artemis_stablecoin_transfer_volume
    , stablecoin_data.p2p_stablecoin_tokenholder_count
    , stablecoin_data.p2p_stablecoin_txns
    , stablecoin_data.p2p_stablecoin_dau
    , stablecoin_data.p2p_stablecoin_transfer_volume

    -- Supply Data
    , burns_supply_data.burns_native as burns_native

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- Bespoke Metrics
    , fundamental_data.returning_users
    , fundamental_data.new_users
    , fundamental_data.low_sleep_users
    , fundamental_data.high_sleep_users
    , fundamental_data.sybil_users
    , fundamental_data.non_sybil_users
    , fundamental_data.dau_over_100 AS dau_over_100_balance

    -- Lending Data
    , protocol_datahub_data.lending_deposits as chain_lending_deposits
    , protocol_datahub_data.lending_loans as chain_lending_loans

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN fundamental_data USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN defillama_data USING (date)
LEFT JOIN stablecoin_data USING (date)
LEFT JOIN github_data USING (date)
LEFT JOIN contract_data USING (date)
LEFT JOIN nft_metrics USING (date)
LEFT JOIN rolling_metrics USING (date)
LEFT JOIN bsc_dex_volumes USING (date)
LEFT JOIN staked_eth_metrics USING (date)
LEFT JOIN supply_data USING (date)
LEFT JOIN burns USING (date)
LEFT JOIN burns_supply_data USING (date)
LEFT JOIN protocol_datahub_data USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())
