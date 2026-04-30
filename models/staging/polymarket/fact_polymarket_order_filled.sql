{{ config(materialized="table", snowflake_warehouse='POLYMARKET') }}

WITH base AS (
    SELECT 
        parquet_raw:id::VARCHAR as order_id,
        SPLIT(parquet_raw:id::VARCHAR, '_')[0]::VARCHAR as transaction_hash,
        SPLIT(parquet_raw:id::VARCHAR, '_')[1]::VARCHAR as order_hash,
        TO_TIMESTAMP(parquet_raw:fill_timestamp::BIGINT) as fill_timestamp,
        REGEXP_SUBSTR(parquet_raw:block_range::VARCHAR , '\\d+') AS block_number,
        parquet_raw:maker::VARCHAR AS maker_address,
        parquet_raw:maker_amount_filled::FLOAT as maker_amount_filled,
        parquet_raw:maker_asset_id::VARCHAR as maker_asset_id,
        parquet_raw:taker::VARCHAR as taker_address,
        parquet_raw:taker_amount_filled::FLOAT as taker_amount_filled,
        parquet_raw:fee::FLOAT as fee,
        parquet_raw:vid::BIGINT as vid,
        parquet_raw:_gs_chain::STRING as chain,
        parquet_raw:_gs_gid::STRING as gid
    FROM {{ source("POLYMARKET_STREAM", "FACT_POLYMARKET_ORDER_FILLED") }}
), market_metadata AS (
    SELECT 
        DISTINCT condition_id,
        question,
        description,
        outcome,
        market_slug,
        tags,
        token_id,
        winner,
        accepting_orders
    FROM {{ ref("fact_polymarket_market_metadata") }}
)
SELECT
    a.*,
    b.condition_id,
    b.question,
    b.description,
    b.outcome,
    b.market_slug,
    b.tags,
    b.winner,
    b.accepting_orders
FROM base a
LEFT JOIN market_metadata b ON a.maker_asset_id = b.token_id