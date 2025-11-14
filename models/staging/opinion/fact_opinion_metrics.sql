{{
    config(
        materialized="incremental",
        unique_key="date",
        snowflake_warehouse="OPINION",
    )
}}

WITH orderfills AS (
    SELECT
        block_number,
        block_timestamp,
        tx_hash,
        contract_address,

        topic_2 as maker, 
        topic_3 as taker,
        PC_DBT_DB.PROD.HEX_TO_INT(SUBSTR(data, 3 + 64 * 0, 64))::STRING AS makerAssetId,
        PC_DBT_DB.PROD.HEX_TO_INT(SUBSTR(data, 3 + 64 * 1, 64))::STRING AS takerAssetId,
        TO_DOUBLE(PC_DBT_DB.PROD.HEX_TO_INT(SUBSTR(data, 3 + 64 * 2, 64))) AS makerAmountFilled,
        TO_DOUBLE(PC_DBT_DB.PROD.HEX_TO_INT(SUBSTR(data, 3 + 64 * 3, 64))) AS takerAmountFilled,
        TO_DOUBLE(PC_DBT_DB.PROD.HEX_TO_INT(SUBSTR(data, 3 + 64 * 4, 64))) AS fee

    FROM {{ source('BSC_FLIPSIDE', 'fact_event_logs') }}
    WHERE LOWER(contract_address) = LOWER('0x5F45344126D6488025B0b84A3A8189F2487a7246')
      AND topic_0 = '0xd0a08e8c493f9c94f29311604c9de1b4e8c8d4c06bd0c789af57f2d65bfec0f6'
      {% if is_incremental() %}
      AND block_timestamp::date >= (SELECT dateadd('day', -3, MAX(block_timestamp::date)) FROM {{ this }})
      {% endif %}
),

vol AS (
    SELECT
        DATE_TRUNC('day', block_timestamp) AS day,
        tx_hash,
        CASE
            WHEN makerAssetId = '0' THEN (takerAmountFilled / 2) / 1e18
            WHEN takerAssetId = '0' THEN (makerAmountFilled / 2) / 1e18
        END AS volume,
        fee / 1e18 as spot_fees,
        maker
    FROM orderfills
)

SELECT
    day as date,
    COUNT(DISTINCT tx_hash) AS spot_txns,
    SUM(volume) AS spot_volume,
    SUM(spot_fees) AS spot_fees,
    COUNT(DISTINCT maker) AS dau
FROM vol
GROUP BY date
ORDER BY date