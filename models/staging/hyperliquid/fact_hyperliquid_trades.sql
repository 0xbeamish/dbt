{{
    config(
        materialized="incremental",
        snowflake_warehouse="MEDIUM",
        unique_key=["transaction_hash", "trade_id", "order_id"],
    )
}}
WITH node_fills AS (
    select
        DATE(TO_TIMESTAMP(parquet_raw:time::BIGINT/1000)) AS date,
        TO_TIMESTAMP(parquet_raw:time::BIGINT/1000) as trade_timestamp,
        parquet_raw:from_address::VARCHAR as from_address,
        parquet_raw:hash::VARCHAR as transaction_hash,
        parquet_raw:coin::VARCHAR as coin,
        parquet_raw:feeToken::VARCHAR as fee_token,
        parquet_raw:fee::FLOAT as fee,
        parquet_raw:dir::VARCHAR AS direction,
        parquet_raw:closedPnl::FLOAT as closed_pnl,
        parquet_raw:crossed::BOOLEAN as crossed,
        parquet_raw:tid::BIGINT as trade_id,
        parquet_raw:oid::BIGINT as order_id,
        parquet_raw:cloid::VARCHAR AS client_order_id,
        -- BID vs. ASK
        parquet_raw:side::VARCHAR as side,
        parquet_raw:startPosition::FLOAT as start_position,
        parquet_raw:px::FLOAT as price,
        parquet_raw:sz::FLOAT as size,
        _load_timestamp_utc as _load_timestamp_utc
    from {{ source('SNOWPIPE_DB', 'FACT_HYPERLIQUID_TRADES') }}
), node_trades AS (
    SELECT
        DATE(parquet_raw:time::TIMESTAMP) as date,
        TO_TIMESTAMP(parquet_raw:time::TIMESTAMP) as trade_timestamp,
        side_info.value:user::VARCHAR as from_address,
        parquet_raw:hash::VARCHAR as transaction_hash,
        parquet_raw:coin::VARCHAR as coin,
        side_info.value:oid::BIGINT as order_id,
        parquet_raw:px::FLOAT as price,
        parquet_raw:side::VARCHAR as side,
        side_info.value:start_pos::FLOAT as start_position,
        parquet_raw:sz::FLOAT as size,
        _load_timestamp_utc as _load_timestamp_utc
    FROM {{ source('PROD_LANDING', 'fact_hyperliquid_node_trades') }},
    LATERAL FLATTEN(input => parquet_raw:side_info) side_info
), node_fills_by_block_base AS (
    SELECT
        DATE(parquet_raw:block_time::TIMESTAMP) as date,
        parquet_raw:block_time::TIMESTAMP as trade_timestamp,
        parquet_raw:block_number::BIGINT as block_number,
        events.value[0]::VARCHAR as from_address,
        PARSE_JSON(TRANSLATE(events.value[1]::VARCHAR, '{}"', '[]\'')) as trade_data,
        ARRAY_SIZE(trade_data) as trade_data_length,
        _load_timestamp_utc
    FROM {{source('SNOWPIPE_DB', 'FACT_HYPERLIQUID_NODE_FILLS_BY_BLOCK')}},
    LATERAL FLATTEN(input => parquet_raw:events) events
),
node_fills_by_block AS (
    SELECT
        date,
        trade_timestamp,
        block_number,
        from_address,
        trade_data[0] AS coin,
        trade_data[1]::FLOAT AS price,
        trade_data[2]::FLOAT AS size,
        trade_data[3] AS side,
        trade_data[4] AS time,
        trade_data[5]::FLOAT AS start_position,
        trade_data[6] AS direction,
        trade_data[7]::FLOAT AS closed_pnl,
        trade_data[8] AS transaction_hash,
        trade_data[9] AS order_id,
        trade_data[10] AS crossed,
        trade_data[11]::FLOAT AS fee,
        CASE 
            WHEN trade_data_length = 14 THEN trade_data[12]
            WHEN trade_data_length = 15 THEN trade_data[12]
            WHEN trade_data_length = 16 THEN trade_data[13]
            WHEN trade_data_length = 17 THEN trade_data[13]
        END AS trade_id,
        CASE
            WHEN trade_data_length = 14 THEN trade_data[13] 
            WHEN trade_data_length = 15 THEN trade_data[14]
            WHEN trade_data_length = 16 THEN trade_data[14]
            WHEN trade_data_length = 17 THEN trade_data[15]
        END AS fee_token,
        _load_timestamp_utc
    FROM node_fills_by_block_base
)
, metadata AS (
    WITH all_mappings AS (
        SELECT 
            a.name,
            a.index,
            b.name AS id,
            b.tokens::ARRAY AS token_array,
            b.tokens[0]::INT AS base_asset_index,
            b.tokens[1]::INT AS quote_asset_index
        FROM {{ source('HYPERLIQUID_INFO', 'tokens') }} a
        LEFT JOIN {{ source('HYPERLIQUID_INFO', 'universe') }} b
            ON a.index = b.index
    )

    SELECT 
        am.id
        , am.base_asset_index
        , t.name AS base_asset
        , am.quote_asset_index
        , t2.name AS quote_asset
    FROM all_mappings am 
    LEFT JOIN {{ source('HYPERLIQUID_INFO', 'tokens') }} t
        ON am.base_asset_index = t.index
    LEFT JOIN {{ source('HYPERLIQUID_INFO', 'tokens') }} t2
        ON am.quote_asset_index = t2.index
)

, unioned AS (
    SELECT
        coin,
        date,
        trade_timestamp,
        from_address,
        transaction_hash,
        fee_token,
        fee,
        direction,
        closed_pnl,
        crossed,
        trade_id,
        order_id,
        client_order_id,
        side,
        start_position,
        price,
        size,
        _load_timestamp_utc
    FROM node_fills 

    UNION ALL

    SELECT 
        -- Add coin columns and null out those not in common
        coin,
        date,
        trade_timestamp,
        from_address,
        transaction_hash,
        NULL AS fee_token,
        NULL AS fee,
        NULL AS direction,
        NULL AS closed_pnl,
        NULL AS crossed,
        NULL AS trade_id,
        order_id,
        NULL AS client_order_id,
        side,
        start_position,
        price,
        size,
        _load_timestamp_utc
    FROM node_trades

    UNION ALL 

    SELECT 
        coin,
        date,
        trade_timestamp,
        from_address,
        transaction_hash,
        fee_token,
        fee,
        direction,
        closed_pnl,
        crossed,
        trade_id,
        order_id,
        NULL AS client_order_id,
        side,
        start_position,
        price,
        size,
        _load_timestamp_utc
    FROM node_fills_by_block
)

SELECT
    date,
    trade_timestamp,
    from_address,
    transaction_hash,
    coalesce(metadata.base_asset, unioned.coin) as base_asset,
    coalesce(metadata.quote_asset, 'USDC') as quote_asset,
    fee_token,
    fee,
    direction,
    case 
        when direction in ('Buy', 'Sell') then 'spot'
        else 'perp'
    end as trade_type,
    closed_pnl,
    crossed,
    trade_id,
    order_id,
    client_order_id,
    side,
    start_position,
    price,
    size,
    _load_timestamp_utc
FROM unioned
LEFT JOIN metadata
    ON unioned.coin = metadata.id
WHERE
    1=1
    {% if is_incremental() %}
    AND trade_timestamp > (SELECT MAX(trade_timestamp) FROM {{ this }})
    {% endif %}
QUALIFY ROW_NUMBER() OVER (PARTITION BY transaction_hash, trade_id, order_id ORDER BY _load_timestamp_utc DESC) = 1