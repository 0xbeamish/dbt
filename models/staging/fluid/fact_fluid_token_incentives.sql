{{ config(materialized="table", snowflake_warehouse="FLUID") }}


-- https://thedefiant.io/news/defi/instadapp-proposes-rebrand-and-new-tokenomics-following-fluid-launch
WITH claims as (
    SELECT 
        block_timestamp::date as date,
        PC_DBT_DB.PROD.hex_to_int('0x' || SUBSTRING(data, 67, 64))::number / 1e18 as amount,
    FROM {{ source('ETHEREUM_FLIPSIDE', 'fact_event_logs') }}
    where topic_0 = '0x309cb1c0dc6ce0f02c0c35cc1f46bbe61ec9deb311d101b87e7d25bd0b647fd7'
    and contract_address IN (
        '0x7060fe0dd3e31be01efac6b28c8d38018fd163b0',
        '0xbabb3f87424d900abd83c807c1e01a22a54e726f',
        '0xb48bbe313edb7faaa28c03684d48f58dd7dea239',
        '0xd833484b198d3d05707832cc1c2d62b520d95b8a'
    )    
),
price as (
    SELECT
        hour::date as date,
        MAX(price) as price
    FROM {{ source('ETHEREUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    WHERE lower(token_address) = lower('0x6f40d4A6237C257fff2dB00FA0510DeEECd303eb')
    group by 1
)
SELECT 
    c.date,
    SUM(c.amount) as amount_raw,
    SUM(c.amount * p.price) as amount_usd
FROM claims c
LEFT JOIN price p
    ON p.date = c.date
GROUP BY 1