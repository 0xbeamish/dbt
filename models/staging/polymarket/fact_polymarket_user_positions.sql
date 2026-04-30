{{ config(materialized="table", snowflake_warehouse='POLYMARKET') }}

WITH base AS (
    SELECT 
        parquet_raw:user_id::STRING as user_id,
        -- https://docs.polymarket.com/developers/gamma-markets-api/get-markets
        parquet_raw:token_id::STRING as clob_token_id,
        REGEXP_SUBSTR(parquet_raw:block_range::VARCHAR , '\\d+') AS block_number,
        parquet_raw:total_bought::FLOAT as total_bought,
        parquet_raw:amount::FLOAT as amount,
        parquet_raw:avg_price::FLOAT as avg_price,
        parquet_raw:realized_pnl::FLOAT as realized_pnl,
        parquet_raw:vid::BIGINT as vid,
        parquet_raw:_gs_chain::STRING as chain,
        parquet_raw:_gs_gid::STRING as gid,
        _load_timestamp_utc
    FROM {{ source("POLYMARKET_STREAM", "FACT_POLYMARKET_USER_POSITIONS") }}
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
    b.question,
    b.description,
    b.market_slug,
    b.tags,
    b.winner,
    b.accepting_orders
FROM base a
LEFT JOIN market_metadata b ON a.clob_token_id = b.token_id