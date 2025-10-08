{{
    config(
        materialized="table",
        snowflake_warehouse="FOUR_MEME",
    )
}}

SELECT 
    block_timestamp::date as date,
    COUNT(DISTINCT from_address) as dau,
    COUNT(DISTINCT TX_HASH) as trades
FROM {{ source("BSC_FLIPSIDE", "fact_transactions") }}
WHERE lower(to_address) IN (
    lower('0xEC4549caDcE5DA21Df6E6422d448034B5233bFbC'),
    lower('0x5c952063c7fc8610FFDB798152D69F0B9550762b')
)
group by 1