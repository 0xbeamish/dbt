{{ config(materialized="table", snowflake_warehouse='POLYMARKET') }}
WITH base AS (
    SELECT 
        parquet_raw:user_id::STRING as user_id,
        parquet_raw:asset::STRING as clob_token_id,
        parquet_raw:balance::FLOAT as balance,
        REGEXP_SUBSTR(parquet_raw:block_range::VARCHAR , '\\d+') AS block_number,
        parquet_raw:vid::BIGINT as vid,
        parquet_raw:_gs_chain::STRING as chain,
        parquet_raw:_gs_gid::STRING as gid,
        _load_timestamp_utc
    FROM {{ source("POLYMARKET_STREAM", "FACT_POLYMARKET_USER_BALANCES") }}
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
LEFT JOIN market_metadata b ON a.clob_token_id = b.token_id
