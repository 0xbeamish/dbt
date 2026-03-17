{{
    config(
        materialized="incremental",
        unique_key="date",
        incremental_strategy="merge",
        snowflake_warehouse="FOUR_MEME",
    )
}}


SELECT
    block_timestamp::date as date,
    COUNT(DISTINCT tx_hash) as tokens_graduated
FROM {{ source("BSC_FLIPSIDE", "fact_traces") }}
WHERE (
    ORIGIN_FUNCTION_SIGNATURE ILIKE '0xa34aa3d2%' OR
    ORIGIN_FUNCTION_SIGNATURE ILIKE '0xe3412e3d%' OR
    ORIGIN_FUNCTION_SIGNATURE ILIKE '0x55110640%'
)
AND lower(ORIGIN_TO_ADDRESS) IN (
  lower('0xec4549cadce5da21df6e6422d448034b5233bfbc'),
  lower('0x5c952063c7fc8610ffdb798152d69f0b9550762b')
)
{% if is_incremental() %}
AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
group by 1