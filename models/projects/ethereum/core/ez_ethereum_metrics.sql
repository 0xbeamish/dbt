-- depends_on {{ ref("fact_ethereum_transactions_v2") }}
-- depends_on {{ ref('fact_ethereum_block_producers_silver') }}
-- depends_on {{ ref('fact_ethereum_amount_staked_silver') }}
-- depends_on {{ ref('fact_ethereum_p2p_transfer_volume') }}

{{
    config(
        materialized="incremental",
        snowflake_warehouse="ETHEREUM",
        database="ethereum",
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
        WHERE date >= '2015-08-07'
        AND date < to_date(sysdate())
    )
    , fundamental_data AS ({{ get_fundamental_data_for_chain("ethereum", "v2") }})
    , market_data AS ({{ get_coingecko_metrics("ethereum") }})
    , stablecoin_data AS ({{ get_stablecoin_metrics_by_chain("ethereum", backfill_date) }})
    , staking_data AS ({{ get_staking_metrics("ethereum") }})
    , censored_block_metrics AS ({{ get_censored_block_metrics("ethereum") }})
    , revenue_data AS (
        SELECT 
            date
            , revenue
            , native_token_burn AS revenue_native
        FROM {{ ref("agg_daily_ethereum_revenue") }}
    )
    , github_data AS ({{ get_github_metrics("ethereum") }})
    , contract_data AS ({{ get_contract_metrics("ethereum") }})
    , validator_queue_data AS (
        SELECT 
            date
            , queue_entry_amount
            , queue_exit_amount
            , queue_active_amount
        FROM {{ ref("fact_ethereum_beacon_chain_queue_entry_active_exit_silver") }}
    )
    , nft_metrics AS ({{ get_nft_metrics("ethereum") }})
    , p2p_metrics AS ({{ get_p2p_metrics("ethereum") }})
    , rolling_metrics AS ({{ get_rolling_active_address_metrics("ethereum") }})
    , da_metrics AS (
        SELECT 
            date
            , blob_fees_native
            , blob_fees
            , blob_size_mib
            , avg_mib_per_second
            , avg_cost_per_mib
            , avg_cost_per_mib_gwei
            , submitters
        FROM {{ ref("fact_ethereum_da_metrics") }}
    )
    , onchain_etf_metrics AS (
        SELECT
            date
            , SUM(net_etf_flow_native) AS onchain_etf_flow_native
            , SUM(net_etf_flow) AS onchain_etf_flow
            , SUM(cumulative_etf_flow_native) AS onchain_cumulative_etf_flow_native
            , SUM(cumulative_etf_flow) AS onchain_cumulative_etf_flow
        FROM {{ ref("ez_ethereum_etf_metrics") }}
        GROUP BY 1
    )
    , coinglass_etf_metrics AS (
        SELECT
            date,
            SUM(etf_flows) as etf_flows,
            SUM(etf_flows_native) as etf_flows_native,
            SUM(etf_aum) as etf_aum,
            SUM(etf_aum_native) as etf_aum_native
        FROM {{ ref("agg_coinglass_etf_metrics_by_ticker") }}
        WHERE asset = 'ethereum'
        GROUP BY date
    )
    , ethereum_dex_volumes AS (
        SELECT 
            date
            , SUM(daily_volume) AS dex_volumes
            , SUM(daily_volume_adjusted) AS adjusted_dex_volumes
        FROM {{ ref("fact_ethereum_daily_dex_volumes") }}
        GROUP BY 1
    )
    , block_rewards_data AS (
        SELECT 
            date
            , block_rewards_native
        FROM {{ ref("fact_ethereum_block_rewards") }}
    )
    , adjusted_dau_metrics AS (
        SELECT 
            date
            , adj_daus AS adjusted_dau
        FROM {{ ref("ez_ethereum_adjusted_dau") }}
    )
    , eth_supply AS (
        SELECT 
            date
            , total_supply
            , issued_supply
            , circulating_supply
            , issuance
        FROM {{ ref("fact_ethereum_eth_supply_estimated") }}
    )
    , application_fees AS (
        SELECT 
            DATE_TRUNC(DAY, date) AS date 
            , SUM(COALESCE(fees, 0)) AS application_fees
        FROM {{ ref("ez_protocol_datahub_by_chain") }}
        WHERE chain = 'ethereum'
        GROUP BY 1
    )
    , avg_tx_value as (
        select date, avg_tx_value
        from {{ ref("ez_ethereum_avg_tx_value") }}
    )

    , net_emissions_holder_revenue as (

            with holder_revenue AS (
                SELECT 
                    date
                    , CASE WHEN date > '2021-08-05' THEN COALESCE(fundamental_data.fees, 0) + COALESCE(da_metrics.blob_fees, 0) -- London hardfork date
                        ELSE 0 END AS holder_revenue
                    , issuance * p.price AS net_emissions
                    , p.price
                    , circulating_supply
                FROM fundamental_data
                LEFT JOIN da_metrics USING (date)
                LEFT JOIN revenue_data USING (date)
                LEFT JOIN market_data p USING (date)
                LEFT JOIN eth_supply USING(date)
            )

        SELECT 
            date,  -- Start of month (e.g., 2025-12-01)
            SUM(net_emissions) OVER (
                ORDER BY date 
                ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
            ) AS trailing_30d_emissions,
            SUM(holder_revenue) OVER (
                ORDER BY date 
                ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
            ) AS trailing_30d_revenue,

            -- Metrics to be used in ez metrics below
            trailing_30d_revenue - trailing_30d_emissions as token_holder_value_accrual,
            
            trailing_30d_emissions / nullif(trailing_30d_revenue, 0) AS net_emissions_to_holder_revenue
        FROM holder_revenue
        QUALIFY date = date_trunc(month, date) -- Can toggle here if we want to make this quarterly
    )
    , stablecoin_fees_data AS ({{ get_stablecoin_fees("ethereum") }})
    , protocol_datahub_data AS (
        SELECT
            date,
            sum(lending_deposits) as lending_deposits,
            sum(lending_loans) as lending_loans,
        FROM {{ ref("fact_protocol_datahub_by_chain_gold") }}
        WHERE chain = 'ethereum'
        GROUP BY 1
    )
    , chain_tvl as (
        {{ get_artemis_tvl_for_chain("ethereum") }}
    )

select
    date_spine.date
    , 'ethereum' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , fundamental_data.dau AS chain_dau
    , adjusted_dau_metrics.adjusted_dau AS chain_dau_adjusted
    , fundamental_data.dau
    , fundamental_data.txns AS chain_txns
    , fundamental_data.txns
    , rolling_metrics.wau AS chain_wau
    , rolling_metrics.mau AS chain_mau
    , chain_tvl.chain_tvl
    , chain_tvl.chain_tvl as tvl -- keeping for backwards compatibility
    , fundamental_data.avg_txn_fee AS chain_avg_txn_fee
    , fundamental_data.median_txn_fee AS chain_median_txn_fee
    , fundamental_data.returning_users
    , fundamental_data.new_users
    , fundamental_data.low_sleep_users
    , fundamental_data.high_sleep_users
    , fundamental_data.sybil_users
    , fundamental_data.non_sybil_users
    , fundamental_data.dau_over_100 AS dau_over_100_balance
    , censored_block_metrics.censored_blocks
    , censored_block_metrics.semi_censored_blocks
    , censored_block_metrics.non_censored_blocks
    , censored_block_metrics.total_blocks_produced
    , censored_block_metrics.percent_censored AS percent_censored_blocks
    , censored_block_metrics.percent_semi_censored AS percent_semi_censored_blocks
    , censored_block_metrics.percent_non_censored AS percent_non_censored_blocks
    , staking_data.total_staked_native
    , staking_data.total_staked_usd
    , staking_data.total_staked_usd AS total_staked
    , validator_queue_data.queue_entry_amount
    , validator_queue_data.queue_exit_amount
    , validator_queue_data.queue_active_amount
    , nft_metrics.nft_trading_volume AS chain_nft_trading_volume
    , p2p_metrics.p2p_native_transfer_volume
    , p2p_metrics.p2p_token_transfer_volume
    , p2p_metrics.p2p_transfer_volume
    , COALESCE(stablecoin_data.artemis_stablecoin_transfer_volume, 0) - COALESCE(stablecoin_data.p2p_stablecoin_transfer_volume, 0) AS non_p2p_stablecoin_transfer_volume
    , COALESCE(ethereum_dex_volumes.dex_volumes, 0) + COALESCE(nft_metrics.nft_trading_volume, 0) + COALESCE(p2p_metrics.p2p_transfer_volume, 0) AS settlement_volume
    , da_metrics.blob_size_mib
    , da_metrics.avg_mib_per_second
    , da_metrics.avg_cost_per_mib_gwei
    , da_metrics.avg_cost_per_mib
    , da_metrics.submitters AS da_dau
    , ethereum_dex_volumes.dex_volumes AS chain_spot_volume
    , ethereum_dex_volumes.adjusted_dex_volumes AS chain_spot_volume_adjusted

    -- Fee Data
    , fundamental_data.fees_native
    , CASE
        WHEN fundamental_data.fees IS NULL THEN (fundamental_data.fees_native * market_data.price) - revenue_data.revenue 
        ELSE fundamental_data.fees - revenue_data.revenue
    END AS priority_fees
    , fundamental_data.fees AS chain_fees
    , da_metrics.blob_fees 
    , COALESCE(fundamental_data.fees, 0) + COALESCE(da_metrics.blob_fees, 0) AS fees
    , fundamental_data.fees_native - revenue_data.revenue_native as validator_fee_allocation_native
    , revenue_data.revenue AS burned_fee_allocation

    -- Bespoke Metrics
    , COALESCE(fees, 0) + COALESCE(blob_fees, 0) + COALESCE(priority_fees, 0) + COALESCE(settlement_volume, 0) + COALESCE(application_fees.application_fees, 0) AS total_economic_activity
    , avg.avg_tx_value AS average_transaction_value

    -- Financial Statements
    , CASE
        WHEN date_spine.date >= '2022-09-15' THEN fundamental_data.fees_native + COALESCE(da_metrics.blob_fees_native, 0) -- After the Merge, Ethereum became PoS, so fees go to validators/stakers
        WHEN date_spine.date >= '2021-08-05' THEN revenue_data.revenue_native -- Before the Merge, Ethereum was PoW, so fees go to miners, but EIP-1559 was implemented on 2021-08-05, introducing burns
        END AS revenue_native
    , CASE
        WHEN date_spine.date >= '2022-09-15' THEN fundamental_data.fees + COALESCE(da_metrics.blob_fees, 0) -- After the Merge, Ethereum became PoS, so fees go to validators/stakers
        WHEN date_spine.date >= '2021-08-05' THEN revenue_data.revenue -- Before the Merge, Ethereum was PoW, so fees go to miners, but EIP-1559 was implemented on 2021-08-05, introducing burns
        END AS revenue
    , revenue_data.revenue + COALESCE(da_metrics.blob_fees, 0) as passive_revenue -- Burns + Blob fees
    , CASE WHEN date_spine.date >= '2022-09-15' THEN fundamental_data.fees - revenue_data.revenue ELSE 0 END as active_revenue -- Fees - Burns (the net gain to active ETH)
    , block_rewards_data.block_rewards_native * market_data.price AS token_incentives
    , (revenue_data.revenue + COALESCE(da_metrics.blob_fees, 0)) + (fundamental_data.fees - revenue_data.revenue) - token_incentives AS earnings

    -- Developer Data
    , github_data.weekly_commits_core_ecosystem
    , github_data.weekly_commits_sub_ecosystem
    , github_data.weekly_developers_core_ecosystem
    , github_data.weekly_developers_sub_ecosystem
    , contract_data.weekly_contracts_deployed
    , contract_data.weekly_contract_deployers

    -- Stablecoin Data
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

    -- ETF Data (Onchain tracking)
    , onchain_etf_metrics.onchain_etf_flow_native
    , onchain_etf_metrics.onchain_etf_flow
    , onchain_etf_metrics.onchain_cumulative_etf_flow_native
    , onchain_etf_metrics.onchain_cumulative_etf_flow

    -- ETF Data (Coinglass API - issuer reported)
    , coinglass_etf_metrics.etf_flows
    , coinglass_etf_metrics.etf_flows_native
    , coinglass_etf_metrics.etf_aum
    , coinglass_etf_metrics.etf_aum_native
    , coinglass_etf_metrics.etf_aum / nullif(market_data.market_cap, 0) as etf_aum_to_mcap

    -- Supply Data
    , block_rewards_data.block_rewards_native AS gross_emissions_native
    , block_rewards_data.block_rewards_native * market_data.price AS gross_emissions
    , COALESCE(revenue_data.revenue, 0) / NULLIF(market_data.price, 0) AS burns_native
    , eth_supply.total_supply AS total_supply_native
    , eth_supply.issued_supply AS outstanding_supply_native
    , eth_supply.circulating_supply AS circulating_supply_native

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- Net Emissions to Holder Revenue
    , net_emissions_holder_revenue.token_holder_value_accrual
    , net_emissions_holder_revenue.net_emissions_to_holder_revenue

    -- Stablecoin Fees
    , stablecoin_fees_data.stablecoin_fees
    , stablecoin_fees_data.stablecoin_fees_native
    , stablecoin_fees_data.avg_stablecoin_fees
    , stablecoin_fees_data.avg_stablecoin_fees_native
    , stablecoin_fees_data.median_stablecoin_fees
    , stablecoin_fees_data.median_stablecoin_fees_native

    -- Lending Data
    , protocol_datahub_data.lending_deposits as chain_lending_deposits
    , protocol_datahub_data.lending_loans as chain_lending_loans

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN fundamental_data USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN stablecoin_data USING (date)
LEFT JOIN censored_block_metrics USING (date)
LEFT JOIN staking_data USING (date)
LEFT JOIN revenue_data USING (date)
LEFT JOIN validator_queue_data USING (date)
LEFT JOIN github_data USING (date)
LEFT JOIN contract_data USING (date)
LEFT JOIN nft_metrics USING (date)
LEFT JOIN p2p_metrics USING (date)
LEFT JOIN rolling_metrics USING (date)
LEFT JOIN da_metrics USING (date)
LEFT JOIN onchain_etf_metrics USING (date)
LEFT JOIN coinglass_etf_metrics USING (date)
LEFT JOIN ethereum_dex_volumes USING (date)
LEFT JOIN block_rewards_data USING (date)
LEFT JOIN eth_supply USING (date)
LEFT JOIN adjusted_dau_metrics USING (date)
LEFT JOIN application_fees USING (date)
LEFT JOIN avg_tx_value avg USING (date)
LEFT JOIN net_emissions_holder_revenue USING (date)
LEFT JOIN stablecoin_fees_data USING (date)
LEFT JOIN protocol_datahub_data USING (date)
LEFT JOIN chain_tvl using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())
