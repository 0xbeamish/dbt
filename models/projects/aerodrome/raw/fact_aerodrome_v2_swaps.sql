{{
    config(
        materialized='incremental',
        snowflake_warehouse='AERODROME',
        incremental_strategy='merge',
        unique_key=['tx_hash', 'event_index'],
        database='aerodrome',
        schema='raw',
        alias='fact_aerodrome_v2_swaps'
    )
}}

WITH pools AS (
    SELECT
        pool_address,
        token0_address,
        token1_address,
        tick_spacing
    FROM {{ ref('fact_aerodrome_v2_pools') }}
),

pool_types AS (
    SELECT
        pool_address,
        CASE
            WHEN tick_spacing >= 100 THEN FALSE
            ELSE TRUE
        END as is_stable_pool
    FROM pools
),
trace_fees_dedup AS (
    SELECT *
    FROM {{ ref('fact_aerodrome_trace_fees') }}
    {% if is_incremental() %}
    WHERE block_timestamp >= (SELECT DATEADD('day', -3, MAX(BLOCK_TIMESTAMP)) FROM {{ this }})
    {% endif %}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY tx_hash, pool_address
        ORDER BY trace_index DESC
    ) = 1
),
swap_events AS (
    SELECT
        e.BLOCK_TIMESTAMP,
        e.EVENT_INDEX,
        'Aerodrome' as app,
        'DeFi' as category,
        'Base' as chain,
        '2' as version,
        e.TX_HASH,
        e.ORIGIN_FROM_ADDRESS as sender,
        DECODED_LOG:recipient::string as recipient,
        e.CONTRACT_ADDRESS as pool_address,
        f.is_stable_pool,
        CASE
            WHEN TRY_CAST(DECODED_LOG:amount0::string AS DECIMAL(38,0)) < 0 THEN p.token1_address
            ELSE p.token0_address
        END as token_in_address,
        CASE
            WHEN TRY_CAST(DECODED_LOG:amount0::string AS DECIMAL(38,0)) > 0 THEN p.token1_address
            ELSE p.token0_address
        END as token_out_address,
        CASE
            WHEN TRY_CAST(DECODED_LOG:amount0::string AS DECIMAL(38,0)) > 0
            THEN ABS(TRY_CAST(DECODED_LOG:amount0::string AS DECIMAL(38,0)))
            ELSE ABS(TRY_CAST(DECODED_LOG:amount1::string AS DECIMAL(38,0)))
        END as amount_in_native,
        CASE
            WHEN TRY_CAST(DECODED_LOG:amount0::string AS DECIMAL(38,0)) < 0
            THEN ABS(TRY_CAST(DECODED_LOG:amount0::string AS DECIMAL(38,0)))
            ELSE ABS(TRY_CAST(DECODED_LOG:amount1::string AS DECIMAL(38,0)))
        END as amount_out_native,
        tf.swap_fee_pct
    FROM {{ source('BASE_FLIPSIDE', 'ez_decoded_event_logs') }} e
    INNER JOIN pools p
        ON LOWER(e.CONTRACT_ADDRESS) = LOWER(p.pool_address)
    LEFT JOIN pool_types f
        ON LOWER(p.pool_address) = LOWER(f.pool_address)
    INNER JOIN trace_fees_dedup tf
        ON e.TX_HASH = tf.tx_hash
        AND LOWER(e.CONTRACT_ADDRESS) = tf.pool_address
    WHERE e.EVENT_NAME ILIKE 'Swap'
        AND TRY_CAST(DECODED_LOG:amount0::string AS DECIMAL(38,0)) != 0
        AND TRY_CAST(DECODED_LOG:amount1::string AS DECIMAL(38,0)) != 0
        {% if is_incremental() %}
            AND e.BLOCK_TIMESTAMP >= (SELECT DATEADD('day', -3, MAX(BLOCK_TIMESTAMP)) FROM {{ this }})
        {% endif %}
),
prices_and_decimals AS (
    SELECT
        se.*,
        tin.DECIMALS as token_in_decimals,
        tin.PRICE as token_in_price,
        tin.SYMBOL as token_in_symbol,
        tout.DECIMALS as token_out_decimals,
        tout.PRICE as token_out_price,
        tout.SYMBOL as token_out_symbol
    FROM swap_events se
    LEFT JOIN {{ source('BASE_FLIPSIDE_PRICE', 'ez_prices_hourly') }} tin
        ON se.token_in_address = tin.TOKEN_ADDRESS
        AND DATE_TRUNC('hour', se.BLOCK_TIMESTAMP) = tin.HOUR
        AND tin.blockchain = 'base'
    LEFT JOIN {{ source('BASE_FLIPSIDE_PRICE', 'ez_prices_hourly') }} tout
        ON se.token_out_address = tout.TOKEN_ADDRESS
        AND DATE_TRUNC('hour', se.BLOCK_TIMESTAMP) = tout.HOUR
        AND tout.blockchain = 'base'
)
SELECT
    pd.BLOCK_TIMESTAMP,
    pd.EVENT_INDEX,
    pd.app,
    pd.category,
    pd.chain,
    pd.version,
    pd.TX_HASH,
    pd.sender,
    pd.recipient,
    pd.pool_address,
    pd.is_stable_pool,
    pd.token_in_address,
    pd.token_in_symbol,
    pd.token_out_address,
    pd.token_out_symbol,
    pd.amount_in_native / POW(10, COALESCE(pd.token_in_decimals, 18)) AS amount_in_native,
    TRY_CAST(pd.amount_in_native AS DECIMAL(38,0)) / POW(10, COALESCE(pd.token_in_decimals, 18)) * pd.token_in_price AS   amount_in_usd,
    pd.amount_out_native / POW(10, COALESCE(pd.token_out_decimals, 18)) AS amount_out_native,
    TRY_CAST(pd.amount_out_native AS DECIMAL(38,0)) / POW(10, COALESCE(pd.token_out_decimals, 18)) * pd.token_out_price as amount_out_usd,
    pd.swap_fee_pct,
    (TRY_CAST(pd.amount_in_native AS DECIMAL(38,0)) / POW(10, COALESCE(pd.token_in_decimals, 18)) * pd.token_in_price * pd.swap_fee_pct) as fee_usd,
    -- 100% of swap fees go to veAERO voters (no LP fee split). Not used in ez_metrics.
    (TRY_CAST(pd.amount_in_native AS DECIMAL(38,0)) / POW(10, COALESCE(pd.token_in_decimals, 18)) * pd.token_in_price * pd.swap_fee_pct) as revenue,
    0 as supply_side_revenue_usd
FROM prices_and_decimals pd
WHERE pd.token_in_decimals IS NOT NULL
AND pd.token_out_decimals IS NOT NULL
AND TRY_CAST(pd.amount_in_native AS DECIMAL(38,0)) / POW(10, COALESCE(pd.token_in_decimals, 18)) * pd.token_in_price < 1e9 -- No swaps above 1B
AND LOWER(pd.token_in_address) != '0xdbfefd2e8460a6ee4955a68582f85708baea60a3' -- Exclude superOETHb
AND LOWER(pd.token_out_address) != '0xdbfefd2e8460a6ee4955a68582f85708baea60a3' -- Exclude superOETHb
ORDER BY pd.BLOCK_TIMESTAMP DESC
