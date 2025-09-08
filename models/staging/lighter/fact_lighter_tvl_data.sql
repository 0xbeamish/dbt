{{ config(
    materialized="table",
    snowflake_warehouse="LIGHTER"
) }}


WITH xfers AS (
    SELECT 
        block_timestamp::date AS date,
        CASE 
            WHEN lower(from_address) = lower('0x3b4d794a66304f130a4db8f2551b0070dfcf5ca7') 
                THEN amount ELSE 0
        END AS withdrawal,
        CASE 
            WHEN lower(to_address) = lower('0x3b4d794a66304f130a4db8f2551b0070dfcf5ca7') 
                THEN amount ELSE 0
        END AS deposit,
        CASE 
            WHEN lower(from_address) = lower('0x3b4d794a66304f130a4db8f2551b0070dfcf5ca7') 
                THEN -amount
            ELSE amount
        END AS net_signed,
        from_address as distinct_depositor
    FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
    WHERE (
        lower(to_address) = lower('0x3b4d794a66304f130a4db8f2551b0070dfcf5ca7')
        OR 
        lower(from_address) = lower('0x3b4d794a66304f130a4db8f2551b0070dfcf5ca7')
    )
    AND lower(contract_address) = lower('0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48')
),
daily_flows AS (
    SELECT 
        date,
        SUM(withdrawal) AS withdrawal,
        SUM(deposit)    AS deposit,
        SUM(net_signed) AS net_flow,
        COUNT(DISTINCT distinct_depositor) AS distinct_depositor
    FROM xfers
    GROUP BY 1
)
SELECT 
    date,
    deposit,
    withdrawal,
    SUM(COALESCE(net_flow,0)) OVER (
        ORDER BY date 
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS tvl,
    distinct_depositor
FROM daily_flows
ORDER BY date