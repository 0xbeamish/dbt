{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
    )
}}

-- Running cumulative USDC balance on Hyperliquid, split by rail (bridge2 vs CCTP).
-- Both CCTP mints (inflows) and burns (outflows) are captured via
-- fact_hyperevm_cctp_usdc_mints and fact_hyperevm_cctp_usdc_burns.
-- Validated against DefiLlama bridge TVL (~$4.8B).
WITH daily_flows AS (
    SELECT
        block_timestamp::date AS date
        , SUM(CASE
            WHEN rail = 'bridge2' AND direction = 'deposit' THEN amount_usd
            WHEN rail = 'bridge2' AND direction = 'withdraw' THEN -amount_usd
            ELSE 0
        END) AS bridge_net
        , SUM(CASE
            WHEN rail = 'cctp' AND direction = 'mint' THEN amount_usd
            WHEN rail = 'cctp' AND direction = 'burn' THEN -amount_usd
            ELSE 0
        END) AS cctp_net
    FROM {{ ref('fact_hyperliquid_usdc_crosschain_flows') }}
    GROUP BY 1
)

SELECT
    date
    , bridge_net
    , cctp_net
    , bridge_net + cctp_net AS total_net_flow
    , SUM(bridge_net) OVER (ORDER BY date) AS bridged_usdc_balance
    , SUM(cctp_net) OVER (ORDER BY date) AS native_cctp_usdc_balance
    , SUM(bridge_net + cctp_net)
        OVER (ORDER BY date)
        AS total_hyperliquid_usdc_balance
FROM daily_flows
