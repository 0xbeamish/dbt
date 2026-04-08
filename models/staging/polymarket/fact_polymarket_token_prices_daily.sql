{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        unique_key=["date", "clob_token_id"],
        incremental_strategy="merge"
    )
}}

WITH raw_fills AS (
    SELECT
        DATE(block_timestamp) AS date,
        block_timestamp,
        decoded_log:makerAssetId::VARCHAR AS maker_asset_id,
        decoded_log:makerAmountFilled::NUMBER AS maker_amount,
        decoded_log:takerAmountFilled::NUMBER AS taker_amount
    FROM {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE LOWER(contract_address) IN (
        LOWER('0x4bfb41d5b3570defd03c39a9a4d8de6bd8b8982e'),
        LOWER('0xc5d563a36ae78145c45a50134d48a1215220f80a')
    )
    AND event_name = 'OrderFilled'
    AND decoded_log:makerAssetId::VARCHAR != '0'
    AND block_timestamp >= '2024-01-01'
    {% if is_incremental() %}
    AND block_timestamp >= (SELECT DATEADD('day', -7, MAX(date)) FROM {{ this }})
    {% endif %}
),

daily_last_trade AS (
    SELECT
        date,
        maker_asset_id AS token_id,
        taker_amount / NULLIF(maker_amount, 0) AS token_price
    FROM raw_fills
    WHERE maker_amount > 0
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY date, maker_asset_id
        ORDER BY block_timestamp DESC
    ) = 1
),

token_first_last AS (
    SELECT
        token_id,
        MIN(date) AS first_date,
        MAX(date) AS last_date
    FROM daily_last_trade
    WHERE token_price BETWEEN 0 AND 1
    GROUP BY 1
),

date_spine AS (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2024-01-01'
      AND date < to_date(sysdate())
    {% if is_incremental() %}
      AND date >= (SELECT DATEADD('day', -7, MAX(date)) FROM {{ this }})
    {% endif %}
),

token_dates AS (
    SELECT d.date, t.token_id
    FROM date_spine d
    INNER JOIN token_first_last t
        ON d.date >= t.first_date
),

forward_filled AS (
    SELECT
        td.date,
        td.token_id,
        LAST_VALUE(dlt.token_price IGNORE NULLS) OVER (
            PARTITION BY td.token_id
            ORDER BY td.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS token_price
    FROM token_dates td
    LEFT JOIN daily_last_trade dlt
        ON td.date = dlt.date
       AND td.token_id = dlt.token_id
)

SELECT
    f.date,
    f.token_id AS clob_token_id,
    CASE
        WHEN m.closed = TRUE
         AND m.winner IS NOT NULL
         AND m.end_date IS NOT NULL
         AND f.date >= m.end_date
            THEN IFF(m.winner, 1::FLOAT, 0::FLOAT)
        ELSE f.token_price
    END AS token_price
FROM forward_filled f
LEFT JOIN {{ ref("fact_polymarket_market_metadata") }} m
    ON f.token_id = m.token_id
WHERE CASE
        WHEN m.closed = TRUE
         AND m.winner IS NOT NULL
         AND m.end_date IS NOT NULL
         AND f.date >= m.end_date
            THEN IFF(m.winner, 1::FLOAT, 0::FLOAT)
        ELSE f.token_price
    END IS NOT NULL
