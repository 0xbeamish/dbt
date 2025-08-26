{{
    config(
        materialized="table",
        snowflake_warehouse="PENDLE"
    )
}}

SELECT
    date
    , chain
    , 'v2' as version
    , asset_address as contract_address
    , symbol
    , tvl_usd as tvl
    , tvl_native
FROM {{ ref("fact_pendle_tvl_by_token_and_chain") }}
UNION ALL
SELECT
    date
    , chain
    , 'boros' as version
    , contract_address
    , symbol
    , balance as tvl
    , balance_native as tvl_native
FROM {{ ref("fact_pendle_boros_arbitrum_market_hub_balance") }}