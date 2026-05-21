{{
    config(
        materialized = "table",
        snowflake_warehouse = "DYDX",
        database = "RESULTS",
        schema = "EZ_METRICS_RAW",
    )
}}

select
    block_timestamp
    , tx_hash
    , 'dydx_v4' as chain
    , 'dydx_v4' as app
    , symbol
    , price
    , null as token_address
from {{ ref('fact_dydx_v4_perps_prices') }}
