{{config(materialized="table", snowflake_warehouse="ARBITRUM")}}

SELECT
    DATE(block_timestamp) AS date
    , SUM(amount) AS revenue_native
    , SUM(amount_usd) AS revenue
FROM {{ source("ARBITRUM_FLIPSIDE", "ez_native_transfers") }}
WHERE LOWER(to_address) IN (
                                LOWER('0x2E041280627800801E90E9Ac83532fadb6cAd99A') -- L1 Surplus Fee
                                , LOWER('0xbF5041Fc07E1c866D15c749156657B8eEd0fb649') --L2 Base Fee
                                , LOWER('0x32e7AF5A8151934F3787d0cD59EB6EDd0a736b1d') -- L2 Surplus Fee
                            )
GROUP BY 1
ORDER BY 1 DESC
