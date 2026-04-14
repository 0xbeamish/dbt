{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPERLIQUID",
        unique_key=["transaction_hash", "order_id"],
    )
}}
WITH metadata AS (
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
SELECT
    DATE(
        TO_TIMESTAMP(
            case
                when LENGTH(parquet_raw:time::BIGINT::string) = 19 then parquet_raw:time::BIGINT/1E9
                else parquet_raw:time::BIGINT/1E3
            end
        )) as date,
    TO_TIMESTAMP(
        case
            when LENGTH(parquet_raw:time::BIGINT::string) = 19 then parquet_raw:time::BIGINT/1E9
            else parquet_raw:time::BIGINT/1E3
        end
    ) as order_timestamp,
    parquet_raw:__index_level_0__::BIGINT AS index_level_0,
    parquet_raw:hash::VARCHAR AS transaction_hash,
    PARSE_JSON(parquet_raw:order_children::VARIANT) AS order_children,
    parquet_raw:order_cloid::VARCHAR AS client_order_id,
    coalesce(metadata.base_asset, parquet_raw:order_coin) as base_asset,
    coalesce(metadata.quote_asset, 'USDC') as quote_asset,
    parquet_raw:order_isPositionTpsl::BOOLEAN AS is_position_tpsl,
    parquet_raw:order_isTrigger::BOOLEAN AS is_trigger,
    parquet_raw:order_limitPx::NUMBER(38, 5) AS limit_price,
    parquet_raw:order_oid::BIGINT AS order_id,
    parquet_raw:order_orderType::VARCHAR AS order_type,
    parquet_raw:order_origSz::NUMBER(38, 5) AS original_size,
    parquet_raw:order_reduceOnly::BOOLEAN AS is_reduce_only,
    parquet_raw:order_side::VARCHAR AS side,
    parquet_raw:order_sz::NUMBER(38, 5) AS size,
    parquet_raw:order_tif::VARCHAR AS tif,
    parquet_raw:order_triggerCondition::VARCHAR AS trigger_condition,
    parquet_raw:order_triggerPx::NUMBER(38,5) AS trigger_price,
    parquet_raw:status::VARCHAR AS status,
    parquet_raw:user::VARCHAR AS from_address,
    _load_timestamp_utc
FROM {{ source("SNOWPIPE_DB", "FACT_HYPERLIQUID_ASXN_NODE_ORDER_STATUSES_HOURLY") }}
LEFT JOIN metadata
    ON parquet_raw:order_coin = metadata.id
{% if is_incremental() %}
WHERE _load_timestamp_utc > (SELECT max(_load_timestamp_utc) FROM {{ this }})
{% endif %}
QUALIFY ROW_NUMBER() OVER (PARTITION BY transaction_hash, order_id ORDER BY _load_timestamp_utc DESC) = 1
