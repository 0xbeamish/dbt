{{
    config(
        materialized="incremental",
        snowflake_warehouse="EXTENDED",
        unique_key="date",
    )
}}

{% if is_incremental() %}
    {% set max_date %}
        (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endset %}
{% endif %}

WITH trades_a AS (
    SELECT
        PC_DBT_DB.PROD.HEX_TO_INT(TRIM(DATA[14]::STRING, '"')) * 0.000001 AS actual_fee, 
        TRANSACTION_HASH_HEX,
        BLOCK_TIME
    FROM zksync_dune.starknet.events
    WHERE LOWER(FROM_ADDRESS_HEX) = '0x062da0780fae50d68cecaa5a051606dc21217ba290969b302db4dd99d2e9b470'
      AND LOWER(TRIM(KEYS[0]::STRING, '"')) = '02e0a012a863e6b614014d113e7285b06e30d2999e42e6e03ba2ef6158b0a8f1'
      AND BLOCK_TIME >= '2025-07-01'
      {% if is_incremental() %}
        AND BLOCK_TIME >= {{ max_date }}
        {% endif %}
),

trades_b AS (
    SELECT
        PC_DBT_DB.PROD.HEX_TO_INT(TRIM(DATA[15]::STRING, '"')) * 0.000001 AS actual_fee,  
        TRANSACTION_HASH_HEX,
        BLOCK_TIME
    FROM zksync_dune.starknet.events
    WHERE LOWER(FROM_ADDRESS_HEX) = '0x062da0780fae50d68cecaa5a051606dc21217ba290969b302db4dd99d2e9b470'
      AND LOWER(TRIM(KEYS[0]::STRING, '"')) = '02e0a012a863e6b614014d113e7285b06e30d2999e42e6e03ba2ef6158b0a8f1'
      AND BLOCK_TIME >= '2025-07-01'
      {% if is_incremental() %}
        AND BLOCK_TIME >= {{ max_date }}
        {% endif %}
),

trades AS (
    SELECT * FROM trades_a
    UNION ALL
    SELECT * FROM trades_b
),

trades_daily AS (
    SELECT
        DATE_TRUNC('day', BLOCK_TIME) AS day,
        COUNT(*) / 2 AS daily_trade_count,  
        AVG(actual_fee) AS daily_avg_fee_per_trade
    FROM trades
    GROUP BY 1
),

liquidations AS (
    SELECT
        PC_DBT_DB.PROD.HEX_TO_INT(TRIM(DATA[8]::STRING, '"')) * 0.000001 AS actual_fee, 
        TRANSACTION_HASH_HEX,
        BLOCK_TIME
    FROM zksync_dune.starknet.events
    WHERE LOWER(FROM_ADDRESS_HEX) = '0x062da0780fae50d68cecaa5a051606dc21217ba290969b302db4dd99d2e9b470'
      AND LOWER(TRIM(KEYS[0]::STRING, '"')) = '0320efd552d992294b62e23bcfa29f7703b7b899c22eb04973d36655afd06ddf'
      AND BLOCK_TIME >= '2025-07-01'
      {% if is_incremental() %}
        AND BLOCK_TIME >= {{ max_date }}
      {% endif %}
),

events AS (
    SELECT * FROM trades
    UNION ALL
    SELECT * FROM liquidations
),

fees_daily AS (
    SELECT
        DATE_TRUNC('day', BLOCK_TIME) AS day,
        SUM(actual_fee) AS daily_protocol_fees
    FROM events
    GROUP BY 1
)

SELECT
    f.day as date,
    COALESCE(f.daily_protocol_fees, 0) AS perp_fees,
    COALESCE(td.daily_trade_count, 0) AS daily_trade_count,
    COALESCE(td.daily_avg_fee_per_trade, 0) AS daily_avg_fee_per_trade
FROM fees_daily f
LEFT JOIN trades_daily td ON f.day = td.day
WHERE f.day >= '2025-08-01'
ORDER BY f.day