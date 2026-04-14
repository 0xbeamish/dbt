{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPERLIQUID",
        unique_key=["timestamp", "from_address", "coin"],
    )
}}

WITH base AS (
    SELECT
        json_raw:timestamp::TIMESTAMP_NTZ(6) AS timestamp,
        json_raw:response:address::VARCHAR AS address,
        json_raw:response:perpetual::VARIANT AS perp_data,
        json_raw:response:perpetual:assetPositions::VARIANT AS perp_asset_positions,
        _load_timestamp_utc
    FROM {{ source("SNOWPIPE_DB", "FACT_HYPERLIQUID_ASXN_PERP_AND_SPOT_BALANCES_HOURLY") }}
    WHERE
        NOT ARRAY_CONTAINS('_metadata'::VARIANT, OBJECT_KEYS(json_raw))
        AND ARRAY_CONTAINS('perpetual'::VARIANT, OBJECT_KEYS(json_raw:response))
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
), perp_balances AS (
    SELECT
        DATE(timestamp) AS date,
        timestamp,
        address AS from_address,
        perp_data:crossMaintenanceMarginUsed::NUMBER(38, 5) AS cross_maintenance_margin_used,
        perp_data:crossMarginSummary:accountValue::NUMBER(38, 5) AS cross_margin_summary_account_value,
        perp_data:crossMarginSummary:totalMarginUsed::NUMBER(38, 5) AS cross_margin_summary_total_margin_used,
        perp_data:crossMarginSummary:totalNtlPos::NUMBER(38, 5) AS cross_margin_summary_total_ntl_pos,
        perp_data:crossMarginSummary:totalRawUsd::NUMBER(38, 5) AS cross_margin_summary_total_raw_usd,
        perp_data:marginSummary:accountValue::NUMBER(38, 5) AS margin_summary_account_value,
        perp_data:marginSummary:totalMarginUsed::NUMBER(38, 5) AS margin_summary_total_margin_used,
        perp_data:marginSummary:totalNtlPos::NUMBER(38, 5) AS margin_summary_total_ntl_pos,
        perp_data:marginSummary:totalRawUsd::NUMBER(38, 5) AS margin_summary_total_raw_usd,
        perp_data:time::BIGINT AS time,
        perp_data:withdrawable::NUMBER(38, 5) AS withdrawable,
        perp_asset_positions.value:type::VARCHAR AS type,
        perp_asset_positions.value:position:coin::VARCHAR AS coin,
        perp_asset_positions.value:position:liquidationPx::VARCHAR AS liquidation_px,
        perp_asset_positions.value:position:liquidationPx::NUMBER(38, 5) AS liquidation_px_number,
        perp_asset_positions.value:position:marginUsed::NUMBER(38, 5) AS margin_used,
        perp_asset_positions.value:position:maxLeverage::BIGINT AS max_leverage,
        perp_asset_positions.value:position:positionValue::NUMBER(38, 5) AS position_value,
        perp_asset_positions.value:position:returnOnEquity::NUMBER(38, 5) AS return_on_equity,
        perp_asset_positions.value:position:szi::NUMBER(38, 5) AS szi,
        perp_asset_positions.value:position:unrealizedPnl::NUMBER(38, 5) AS unrealized_pnl,
        perp_asset_positions.value:position:cumFunding:allTime::NUMBER(38, 5) AS cum_funding_all_time,
        perp_asset_positions.value:position:cumFunding:sinceChange::NUMBER(38, 5) AS cum_funding_since_change,
        perp_asset_positions.value:position:cumFunding:sinceOpen::NUMBER(38, 5) AS cum_funding_since_open,
        perp_asset_positions.value:position:entryPx::NUMBER(38, 5) AS entry_px,
        perp_asset_positions.value:position:leverage:rawUsd::NUMBER(38, 5) AS leverage_raw_usd,
        perp_asset_positions.value:position:leverage:type::VARCHAR AS leverage_type,
        perp_asset_positions.value:position:leverage:value::BIGINT AS leverage_value,
        _load_timestamp_utc
    FROM base, LATERAL FLATTEN(input => perp_asset_positions, outer => TRUE) perp_asset_positions
)
SELECT
    date,
    timestamp,
    from_address,
    coalesce(metadata.base_asset, perp_balances.coin) as base_asset,
    coalesce(metadata.quote_asset, 'USDC') as quote_asset,
    cross_maintenance_margin_used,
    cross_margin_summary_account_value,
    cross_margin_summary_total_margin_used,
    cross_margin_summary_total_ntl_pos,
    cross_margin_summary_total_raw_usd,
    margin_summary_account_value,
    margin_summary_total_margin_used,
    margin_summary_total_ntl_pos,
    margin_summary_total_raw_usd,
    time,
    withdrawable,
    type,
    coin,
    liquidation_px,
    liquidation_px_number,
    margin_used,
    max_leverage,
    position_value,
    return_on_equity,
    szi,
    unrealized_pnl,
    cum_funding_all_time,
    cum_funding_since_change,
    cum_funding_since_open,
    entry_px,
    leverage_raw_usd,
    leverage_type,
    leverage_value,
    _load_timestamp_utc
FROM perp_balances
LEFT JOIN metadata ON
    perp_balances.coin = metadata.id
QUALIFY ROW_NUMBER() OVER (PARTITION BY timestamp, from_address, coin ORDER BY _load_timestamp_utc DESC) = 1
