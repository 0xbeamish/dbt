{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        snowflake_warehouse="ONDO",
        unique_key=["block_timestamp", "tx_hash", "asset", "execution_id"]
    )
}}

SELECT
    l.block_timestamp
    , 'ethereum' AS chain
    , l.tx_hash
    , l.decoded_log:"asset"::VARCHAR AS asset
    , l.decoded_log:"executionId"::INT AS execution_id
    , l.decoded_log:"chainId"::INT AS chain_id
    , l.decoded_log:"price" / 1e18 AS price
    , l.decoded_log:"quantity"::BIGINT / POW(10, s.decimals) AS quantity
    , l.decoded_log:"side"::INT AS side
    , l.origin_from_address
    , s.symbol
    , price * quantity AS volume_usd
FROM {{ source("ETHEREUM_FLIPSIDE", "ez_decoded_event_logs") }} l
INNER JOIN {{ ref("fact_ondo_gm_symbols") }} s
    ON asset = s.contract_address
WHERE l.contract_address = '0x2c158bc456e027b2affccadf1bdbd9f5fc4c5c8c' -- GMTokenManager contract
    AND l.topic_0 = '0xdfe4debbd7bc491e9db43820916e30a4ef9490863fc22b1e79e2f76013901035' -- TradeExecuted events
    {% if is_incremental() %}
        AND l.block_timestamp >= (select max(block_timestamp) from {{ this }})
    {% endif %}
