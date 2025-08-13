{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPERLIQUID",
        unique_key=["transaction_hash", "trade_id", "order_id"],
    )
}}
WITH base AS (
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
    where
        1=1
        {% if is_incremental() %}
        AND trade_timestamp > (SELECT MAX(trade_timestamp) FROM {{ this }})
        {% endif %}
), metadata AS (
    SELECT 
        a.name,
        a.index,
        b.name AS id
    FROM {{ source('HYPERLIQUID_INFO', 'tokens') }} a
    INNER JOIN {{ source('HYPERLIQUID_INFO', 'universe') }} b
        ON a.index = b.index
)
SELECT
    COALESCE(metadata.name, base.coin) AS coin,
    base.* EXCLUDE(coin)
FROM base
LEFT JOIN metadata
    ON base.coin = metadata.id
