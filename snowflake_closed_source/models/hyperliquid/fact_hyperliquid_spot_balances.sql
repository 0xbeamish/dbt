{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPERLIQUID",
        unique_key=["timestamp", "from_address", "base_asset"],
    )
}}

WITH base AS (
    SELECT
        json_raw:timestamp::TIMESTAMP_NTZ(6) AS timestamp,
        json_raw:response:address::VARCHAR AS address,
        json_raw:response:spot::VARIANT:balances AS spot_balances,
        _load_timestamp_utc
    FROM {{ source("SNOWPIPE_DB", "FACT_HYPERLIQUID_ASXN_PERP_AND_SPOT_BALANCES_HOURLY") }}
    WHERE
        NOT ARRAY_CONTAINS('_metadata'::VARIANT, OBJECT_KEYS(json_raw))
        AND ARRAY_CONTAINS('spot'::VARIANT, OBJECT_KEYS(json_raw:response))
        {% if is_incremental() %}
        AND _load_timestamp_utc > (SELECT max(_load_timestamp_utc) FROM {{ this }})
        {% endif %}
), metadata AS (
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
), spot_balances AS (
    SELECT
        DATE(timestamp) AS date,
        timestamp,
        address AS from_address,
        spot_balances.value:coin::VARCHAR AS coin,
        spot_balances.value:entryNtl::NUMBER(38, 5) AS entry_ntl,
        spot_balances.value:hold::NUMBER(38, 5) AS hold,
        spot_balances.value:token::BIGINT AS token,
        spot_balances.value:total::NUMBER(38, 5) AS total,
        _load_timestamp_utc
    FROM base,LATERAL FLATTEN(input => spot_balances) spot_balances
)
SELECT
    date,
    timestamp,
    from_address,
    coalesce(metadata.base_asset, spot_balances.coin) as base_asset,
    coalesce(metadata.quote_asset, 'USDC') as quote_asset,
    spot_balances.entry_ntl,
    spot_balances.hold,
    spot_balances.token,
    spot_balances.total,
    _load_timestamp_utc
FROM spot_balances
LEFT JOIN metadata
    ON spot_balances.coin = metadata.id
QUALIFY ROW_NUMBER() OVER (PARTITION BY timestamp, from_address, coin ORDER BY _load_timestamp_utc DESC) = 1
