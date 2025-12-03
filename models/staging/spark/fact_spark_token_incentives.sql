{{
    config(
        materialized="incremental"
        , snowflake_warehouse="SPARK"
        , unique_key="date"
        )
}}

SELECT 
    block_timestamp::date as date
    , contract_address
    , 'SPK' as token
    , sum(amount) as token_incentives
    , sum(amount_native) as token_incentives_native
FROM {{ ref('fact_ethereum_token_transfers') }}
WHERE contract_address = lower('0xc20059e0317de91738d13af027dfc4a50781b066')
AND from_address in (lower('0x173e314C7635B45322cd8Cb14f44b312e079F3af'))
{% if is_incremental() %}
    and block_timestamp >= (select dateadd(day, -3, max(date)) from {{ this }})
{% endif %}
GROUP BY 1, 2