{{
    config(
        materialized="incremental",
        snowflake_warehouse="KAMINO",
        unique_key="date",
    )
}}


with kmno_price as (
    SELECT
        hour,
        price
    FROM
        {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    WHERE token_address = 'KMNo3nJsBXfcpJTVhZcXLW7RmTwTt4GVFE7suUBo9sS'
)
, hex_data as (
    SELECT
        {{ base58_to_hex('instruction:data') }} as hex_data
        , *
    FROM {{ source('SOLANA_FLIPSIDE', 'fact_events') }}
    WHERE TRUE
    AND program_id = 'KdisqEcXbXKaTrBFqeDLhMmBvymLTwj9GmhDcdJyGat'
    {% if is_incremental() %}
        AND block_timestamp >= (select DATEADD('day', -3, max(date)) from {{ this }})
    {% else %}
        AND block_timestamp > date('2024-04-14')
    {% endif %}
)
, base as (
    SELECT
        block_timestamp
        , tx_id
        , {{ big_endian_hex_to_decimal('SUBSTR(hex_data, 17, 8)') }} as amount_raw
        , amount_raw / 1e6 as amount_native
        , amount_native * p.price as amount
    FROM hex_data
    LEFT JOIN kmno_price p ON p.hour = date_trunc('hour', block_timestamp)
    WHERE TRUE
    AND program_id = 'KdisqEcXbXKaTrBFqeDLhMmBvymLTwj9GmhDcdJyGat'
    )
SELECT
    block_timestamp::date as date
    , sum(amount_native) as amount_native
    , sum(amount) as amount
FROM base
GROUP BY 1