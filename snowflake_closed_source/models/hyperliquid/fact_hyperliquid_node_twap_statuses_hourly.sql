{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPERLIQUID",
        unique_key=["state_timestamp", "twap_id"],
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
    ) as state_timestamp,
    coalesce(metadata.base_asset, parquet_raw:state_coin) as state_base_asset,
    coalesce(metadata.quote_asset, 'USDC') as state_quote_asset,
    parquet_raw:state_executedNtl::NUMBER(38, 5) AS state_executed_ntl,
    parquet_raw:state_executedSz::NUMBER(38, 5) AS state_executed_sz,
    parquet_raw:state_minutes::BIGINT AS state_minutes,
    parquet_raw:state_randomize::BOOLEAN AS state_randomize,
    parquet_raw:state_reduceOnly::BOOLEAN AS state_reduce_only,
    parquet_raw:state_side::VARCHAR AS state_side,
    parquet_raw:state_sz::NUMBER(38, 5) AS state_sz,
    parquet_raw:state_user::VARCHAR AS state_user,
    parquet_raw:status::VARCHAR AS status,
    parquet_raw:time::BIGINT AS time,
    parquet_raw:twap_id::BIGINT AS twap_id,
    _load_timestamp_utc
FROM {{ source("SNOWPIPE_DB", "FACT_HYPERLIQUID_ASXN_NODE_TWAP_STATUSES_HOURLY") }}
LEFT JOIN metadata
    ON parquet_raw:state_coin = metadata.id
{% if is_incremental() %}
WHERE _load_timestamp_utc > (SELECT max(_load_timestamp_utc) FROM {{ this }})
{% endif %}
QUALIFY ROW_NUMBER() OVER (PARTITION BY state_timestamp, twap_id ORDER BY _load_timestamp_utc DESC) = 1
