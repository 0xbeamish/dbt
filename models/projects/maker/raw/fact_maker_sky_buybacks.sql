{{
    config(
        materialized="incremental",
        snowflake_warehouse="MAKER",
        unique_key = "date"
    )
}}

SELECT
    block_timestamp::date as date,
    sum(amount_native) as amount_native,
    sum(amount) as amount
FROM {{ ref('fact_ethereum_token_transfers') }}
WHERE contract_address = lower('0x56072C95FAA701256059aa122697B133aDEd9279')
AND FROM_ADDRESS = lower('0x2621CC0B3F3c079c1Db0E80794AA24976F0b9e3c') -- Uni V2 SKY-USDS Pool
AND to_address = lower('0xBE8E3e3618f7474F8cB1d074A26afFef007E98FB') -- Maker MDC Pause Proxy
AND amount_native < 990000000 -- Initial SKY transfer of ~990m that was not a buybacks
-- AND block_timestamp::date = '2025-02-24'
{% if is_incremental() %}
    AND block_timestamp > (select dateadd(day, -3, max(date)) from {{ this }})
{% endif %}
GROUP BY 1