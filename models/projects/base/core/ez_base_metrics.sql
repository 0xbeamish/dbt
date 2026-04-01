-- depends_on {{ ref("fact_base_transactions_v2") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="BASE",
        database="base",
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
        WHERE date >= '2023-06-15' AND date < TO_DATE(SYSDATE())
    )
    , fundamental_data AS ({{ get_fundamental_data_for_chain("base", "v2") }})
    , eth_price AS ({{ get_coingecko_metrics("ethereum") }})
    , stablecoin_data AS ({{ get_stablecoin_metrics_by_chain("base", backfill_date) }})
    , contract_data AS ({{ get_contract_metrics("base") }})
    , expenses_data AS (
        SELECT date, chain, l1_data_cost_native, l1_data_cost
        FROM {{ ref("fact_base_l1_data_cost") }}
    )  -- supply side revenue and fees
    , nft_metrics AS ({{ get_nft_metrics("base") }})
    , p2p_metrics AS ({{ get_p2p_metrics("base") }})
    , rolling_metrics AS ({{ get_rolling_active_address_metrics("base") }})
    , bridge_volume_metrics AS (
        SELECT date, bridge_volume
        FROM {{ ref("fact_base_bridge_bridge_volume") }}
        WHERE chain IS NULL
    )
    , bridge_daa_metrics AS (
        SELECT date, bridge_daa
        FROM {{ ref("fact_base_bridge_bridge_daa") }}
    )
    , base_dex_volumes AS (
        SELECT date, daily_volume AS dex_volumes, daily_volume_adjusted AS adjusted_dex_volumes
        FROM {{ ref("fact_base_daily_dex_volumes") }}
    )
    , adjusted_dau_metrics AS (
        SELECT date, adj_daus AS adjusted_dau
        FROM {{ ref("ez_base_adjusted_dau") }}
    )
    , avg_tx_value as (
        select date, avg_tx_value
        from {{ ref("ez_base_avg_tx_value") }}
    )

    , stablecoin_fees_data AS ({{ get_stablecoin_fees("base") }})
    , protocol_datahub_data AS (
        SELECT
            date,
            sum(lending_deposits) as lending_deposits,
            sum(lending_loans) as lending_loans,
        FROM {{ ref("fact_protocol_datahub_by_chain_gold") }}
        WHERE chain = 'base'
        GROUP BY 1
    )

    , application_fees AS (
        select
            date_trunc(day, date) AS date
            , sum(fees) AS application_fees
        from {{ ref("ez_protocol_datahub_by_chain") }}
        where chain = 'base'
        group by 1
    )
    , chain_tvl AS (
        {{ get_artemis_tvl_for_chain("base") }}
    )

SELECT
    date_spine.date
    , 'base' AS artemis_id
    
    -- Standardized Metrics

    -- Usage Data
    , fundamental_data.dau AS chain_dau
    , adjusted_dau_metrics.adjusted_dau AS chain_dau_adjusted
    , rolling_metrics.wau AS chain_wau
    , rolling_metrics.mau AS chain_mau
    , fundamental_data.dau
    , fundamental_data.txns AS chain_txns
    , fundamental_data.txns
    , base_dex_volumes.dex_volumes AS chain_spot_volume
    , base_dex_volumes.adjusted_dex_volumes AS chain_spot_volume_adjusted
    , nft_metrics.nft_trading_volume AS chain_nft_trading_volume
    , chain_tvl.chain_tvl AS chain_tvl
    , chain_tvl.chain_tvl AS tvl
    , (fundamental_data.fees_native * eth_price.price) / fundamental_data.txns AS chain_avg_txn_fee
    , fundamental_data.median_txn_fee AS chain_median_txn_fee
    , fundamental_data.dau_over_100 AS dau_over_100_balance
    , fundamental_data.sybil_users
    , fundamental_data.non_sybil_users
    , fundamental_data.returning_users
    , fundamental_data.new_users
    , fundamental_data.low_sleep_users
    , fundamental_data.high_sleep_users
    , p2p_metrics.p2p_native_transfer_volume
    , p2p_metrics.p2p_token_transfer_volume
    , p2p_metrics.p2p_transfer_volume
    , COALESCE(artemis_stablecoin_transfer_volume, 0) - COALESCE(stablecoin_data.p2p_stablecoin_transfer_volume, 0) AS non_p2p_stablecoin_transfer_volume
    , COALESCE(base_dex_volumes.dex_volumes, 0) + COALESCE(nft_metrics.nft_trading_volume, 0) + COALESCE(p2p_metrics.p2p_transfer_volume, 0) AS settlement_volume

    -- Fee Data
    , fundamental_data.fees_native
    , fundamental_data.fees
    , expenses_data.l1_data_cost AS l1_fee_allocation
    , COALESCE(fundamental_data.fees, 0) - COALESCE(expenses_data.l1_data_cost, 0) AS treasury_fee_allocation

    -- Bespoke Metrics
    , avg.avg_tx_value AS average_transaction_value

    -- Financial Statements
    , COALESCE(fundamental_data.fees, 0) - COALESCE(expenses_data.l1_data_cost, 0) as passive_revenue
    , COALESCE(fundamental_data.fees, 0) - COALESCE(expenses_data.l1_data_cost, 0) as revenue
    , COALESCE(fundamental_data.fees, 0) - COALESCE(expenses_data.l1_data_cost, 0) AS earnings

    -- Developer Metrics
    , contract_data.weekly_contracts_deployed
    , contract_data.weekly_contract_deployers

    -- Stablecoin Metrics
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

    -- Bridge Metrics
    , bridge_volume_metrics.bridge_volume
    , bridge_daa_metrics.bridge_daa

    -- Stablecoin Fees
    , stablecoin_fees_data.stablecoin_fees
    , stablecoin_fees_data.stablecoin_fees_native
    , stablecoin_fees_data.avg_stablecoin_fees
    , stablecoin_fees_data.avg_stablecoin_fees_native
    , stablecoin_fees_data.median_stablecoin_fees
    , stablecoin_fees_data.median_stablecoin_fees_native
    , coalesce(fees, 0) + coalesce(settlement_volume, 0) + coalesce(application_fees.application_fees, 0) as total_economic_activity

    -- Lending Data
    , protocol_datahub_data.lending_deposits as chain_lending_deposits
    , protocol_datahub_data.lending_loans as chain_lending_loans

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN fundamental_data USING (date)
LEFT JOIN eth_price USING (date)
LEFT JOIN stablecoin_data USING (date)
LEFT JOIN expenses_data USING (date)
LEFT JOIN contract_data USING (date)
LEFT JOIN nft_metrics USING (date)
LEFT JOIN p2p_metrics USING (date)
LEFT JOIN rolling_metrics USING (date)
LEFT JOIN bridge_volume_metrics USING (date)
LEFT JOIN bridge_daa_metrics USING (date)
LEFT JOIN base_dex_volumes USING (date)
LEFT JOIN adjusted_dau_metrics USING (date)
LEFT JOIN avg_tx_value avg on date_spine.date = avg.date
LEFT JOIN stablecoin_fees_data on date_spine.date = stablecoin_fees_data.date
LEFT JOIN protocol_datahub_data on date_spine.date = protocol_datahub_data.date
LEFT JOIN application_fees on date_spine.date = application_fees.date
LEFT JOIN chain_tvl on date_spine.date = chain_tvl.date
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())
