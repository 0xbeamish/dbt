{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["event_id"],
        snowflake_warehouse="BITTENSOR"
    )
}}

WITH prod_events AS (
    SELECT
        TO_TIMESTAMP_NTZ(timestamp) AS timestamp,
        block,
        extrinsic_idx,
        event_idx,
        event_name,
        netuid,
        coldkey,
        hotkey,
        uid,
        target_idx,
        target_limit,
        target_hotkey,
        target_coldkey,
        target_netuid,
        target_json,
        target_block,
        target_bool,
        TO_VARCHAR(tao) AS tao_raw,
        TO_VARCHAR(alpha) AS alpha_raw,
        TO_VARCHAR(fee) AS fee_raw,
        CAST(NULL AS VARCHAR) AS rao_recycled_raw,
        CAST(NULL AS VARCHAR) AS amount_raw,
        CAST(NULL AS VARCHAR) AS actual_fee_raw
    FROM {{ source("PROD_LANDING", "raw_bittensor_events") }}
    WHERE timestamp >= '2023-03-20 18:48:00'
    {% if is_incremental() %}
    AND timestamp >= dateadd('day', -3, (SELECT max(timestamp) FROM {{ this }}))
    {% endif %}
),
dlt_events AS (
    SELECT
        TO_TIMESTAMP_NTZ(timestamp) AS timestamp,
        block,
        extrinsic_idx,
        event_idx,
        event_name,
        netuid,
        coldkey,
        hotkey,
        uid,
        target_idx,
        target_limit,
        target_hotkey,
        target_coldkey,
        target_netuid,
        target_json,
        target_block,
        target_bool,
        TO_VARCHAR(tao) AS tao_raw,
        TO_VARCHAR(alpha) AS alpha_raw,
        TO_VARCHAR(fee) AS fee_raw,
        TO_VARCHAR(rao_recycled) AS rao_recycled_raw,
        TO_VARCHAR(amount) AS amount_raw,
        TO_VARCHAR(actual_fee) AS actual_fee_raw
    FROM {{ source("DLT_LANDING", "raw_bittensor_events") }}
    WHERE timestamp >= '2023-03-20 18:48:00'
    {% if is_incremental() %}
    AND timestamp >= dateadd('day', -3, (SELECT max(timestamp) FROM {{ this }}))
    {% endif %}
),
all_events AS (
    SELECT
        timestamp,
        block,
        extrinsic_idx,
        event_idx,
        event_name,
        netuid,
        coldkey,
        hotkey,
        uid,
        target_idx,
        target_limit,
        target_hotkey,
        target_coldkey,
        target_netuid,
        target_json,
        target_block,
        target_bool,
        tao_raw,
        alpha_raw,
        fee_raw,
        rao_recycled_raw,
        amount_raw,
        actual_fee_raw,
        'PROD_LANDING' AS source_system
    FROM prod_events

    UNION ALL

    SELECT
        timestamp,
        block,
        extrinsic_idx,
        event_idx,
        event_name,
        netuid,
        coldkey,
        hotkey,
        uid,
        target_idx,
        target_limit,
        target_hotkey,
        target_coldkey,
        target_netuid,
        target_json,
        target_block,
        target_bool,
        tao_raw,
        alpha_raw,
        fee_raw,
        rao_recycled_raw,
        amount_raw,
        actual_fee_raw,
        'DLT_LANDING' AS source_system
    FROM dlt_events
),
events_with_ids AS (
    SELECT
        *,
        sha2(
            to_varchar(timestamp) || '|' ||
            coalesce(block::string, '') || '|' ||
            coalesce(extrinsic_idx::string, '') || '|' ||
            coalesce(event_idx::string, '') || '|' ||
            coalesce(event_name, '') || '|' ||
            coalesce(netuid::string, '') || '|' ||
            coalesce(tao_raw, ''),
            256
        ) AS event_id
    FROM all_events
),
deduped_events AS (
    SELECT
        *
    FROM events_with_ids
    QUALIFY ROW_NUMBER() OVER (PARTITION BY event_id ORDER BY timestamp) = 1
)

SELECT
    timestamp,
    CAST(date_trunc('day', timestamp) AS date) AS date,
    block,
    extrinsic_idx,
    event_idx,
    event_name,
    netuid,
    coldkey,
    hotkey,
    uid,
    target_idx,
    target_limit,
    target_hotkey,
    target_coldkey,
    target_netuid,
    target_json,
    target_block,
    target_bool,
    tao_raw AS tao,
    CASE
        WHEN block >= 6747636 THEN
            CASE
                WHEN event_name = 'RAORecycledForRegistrationSet' THEN TRY_TO_DECIMAL(rao_recycled_raw, 38, 0)
                WHEN event_name IN ('Deposit', 'Withdraw') THEN TRY_TO_DECIMAL(amount_raw, 38, 0)
                WHEN event_name = 'TransactionFeePaid' THEN TRY_TO_DECIMAL(actual_fee_raw, 38, 0)
                ELSE TRY_TO_DECIMAL(tao_raw, 38, 0)
            END
        ELSE TRY_TO_DECIMAL(tao_raw, 38, 0)
    END AS tao_numeric,
    TRY_TO_DECIMAL(alpha_raw, 38, 9) AS alpha,
    TRY_TO_DECIMAL(fee_raw, 38, 9) AS fee,
    rao_recycled_raw,
    amount_raw,
    actual_fee_raw,
    source_system,
    event_id
FROM deduped_events
WHERE timestamp >= '2023-03-20 18:48:00'
{% if is_incremental() %}
AND timestamp >= dateadd('day', -3, (SELECT max(timestamp) FROM {{ this }}))
{% endif %}
