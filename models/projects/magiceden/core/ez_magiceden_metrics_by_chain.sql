{{
    config(
        materialized="table",
        snowflake_warehouse="MAGICEDEN",
        database="magiceden",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH
    magiceden_metrics AS (
        SELECT
            date
            , chain
            , SUM(trading_volume) AS daily_trading_volume
            , SUM(active_wallets) AS dau 
            , SUM(total_trades) AS txns
            , SUM(total_platform_fees) AS revenue
            , SUM(total_creator_fees) AS supply_side_fees
            , SUM(total_fees_usd) AS fees
        FROM
            {{ ref('fact_magiceden_metrics_by_chain') }}
        GROUP BY
            date, 
            chain
    )
    , date_chain_spine AS (
        SELECT
            date
            , chain
        FROM {{ ref('dim_date_spine') }}
        CROSS JOIN (SELECT DISTINCT chain FROM magiceden_metrics)
        WHERE 1=1
            AND date < to_date(sysdate())
            AND date >= (SELECT MIN(date) FROM magiceden_metrics)
            AND chain IS NOT NULL
    )

SELECT 
    dcs.date
    , 'magiceden' as artemis_id
    , dcs.chain

    -- Standardized Metrics

    -- NFT Metrics
    , COALESCE(dau, 0) AS nft_dau
    , COALESCE(dau, 0) AS dau 
    , COALESCE(txns, 0) AS nft_txns
    , COALESCE(txns, 0) AS txns
    , COALESCE(supply_side_fees, 0) AS nft_royalties
    , COALESCE(fees, 0) AS nft_fees
    , COALESCE(daily_trading_volume, 0) AS nft_volume

    -- Cash Flow Metrics
    , COALESCE(fees, 0) AS fees
    , COALESCE(revenue, 0) AS treasury_fee_allocation
    , COALESCE(supply_side_fees, 0) AS service_fee_allocation  
    
    -- Financial Metrics
    , COALESCE(revenue, 0) AS passive_revenue
    , COALESCE(revenue, 0) AS revenue

FROM date_chain_spine dcs
LEFT JOIN magiceden_metrics m USING (date, chain)
ORDER BY dcs.date, dcs.chain
