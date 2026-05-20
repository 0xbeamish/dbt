{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPERLIQUID",
        unique_key=["transaction_hash", "trade_id", "order_id"],
        tags=["realtime"]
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
    ) as trade_timestamp,
    parquet_raw:user::VARCHAR AS from_address,
    parquet_raw:hash::VARCHAR AS transaction_hash,
    coalesce(metadata.base_asset, parquet_raw:coin) as base_asset,
    coalesce(metadata.quote_asset, 'USDC') as quote_asset,
    parquet_raw:feeToken::VARCHAR AS fee_token,
    parquet_raw:fee::NUMBER(38, 5) AS fee,
    parquet_raw:dir::VARCHAR AS direction,
    case
        when direction in ('Buy', 'Sell') then 'spot'
        else 'perp'
    end as trade_type,
    parquet_raw:closedPnl::NUMBER(38, 5) AS closed_pnl,
    parquet_raw:crossed::BOOLEAN AS crossed,
    parquet_raw:tid::BIGINT AS trade_id,
    parquet_raw:oid::BIGINT AS order_id,
    parquet_raw:cloid::VARCHAR AS client_order_id,
    parquet_raw:side::VARCHAR AS side,
    parquet_raw:startPosition::NUMBER(38, 5) AS start_position,
    parquet_raw:px::NUMBER(38, 5) AS price,
    parquet_raw:sz::NUMBER(38, 5) AS size,
    parquet_raw:liquidation::BOOLEAN AS liquidation,
    parquet_raw:priorityGas::NUMBER(38, 18) AS priority_gas,
    parquet_raw:__index_level_0__::BIGINT AS index_level_0,
    _load_timestamp_utc
FROM {{ source("SNOWPIPE_DB", "FACT_HYPERLIQUID_ASXN_NODE_FILLS_HOURLY") }}
LEFT JOIN metadata
    ON parquet_raw:coin = metadata.id
{% if is_incremental() %}
WHERE _load_timestamp_utc > (SELECT max(_load_timestamp_utc) FROM {{ this }})
{% endif %}
QUALIFY ROW_NUMBER() OVER (PARTITION BY transaction_hash, trade_id, order_id ORDER BY _load_timestamp_utc DESC) = 1
