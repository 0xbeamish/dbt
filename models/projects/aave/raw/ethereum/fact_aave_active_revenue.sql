{{
    config(
        meta={"share_view_name": "fact_aave_active_revenue"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW"
    )
}}

SELECT
    DATE(block_timestamp) as date
    , SUM(amount) AS active_revenue_native
    , SUM(amount_usd) AS active_revenue
FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
WHERE 1=1 
    AND LOWER(to_address) = LOWER('0x4da27a545c0c5B758a6BA100e3a049001de870f5') -- stkAAVE token contract
    AND LOWER(from_address) = LOWER('0x25F2226B597E8F9514B3F68F00f494cF4f286491') -- Aave Reserve Fund contract
    AND LOWER(contract_address) = LOWER('0x7fc66500c84a76ad7e9c93437bfc5ac33e2ddae9') -- AAVE token contract
GROUP BY 1
ORDER BY 1 DESC