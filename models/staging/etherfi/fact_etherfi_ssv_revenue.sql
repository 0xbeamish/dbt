-- fact_etherfi_ssv_revenue

{{
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "event_index"],
        snowflake_warehouse="ETHERFI",
    )
}}

SELECT 
    block_timestamp,
    transaction_hash,
    event_index,
    block_number,
    lower('0x9D65fF81a3c488d585bBfb0Bfe3c7707c7917f54') as contract_address, -- SSV token
    'STAKING_REWARDS' as fee_source,
    'SSV Validator Rewards' as revenue_source,
    'protocol_revenue' as revenue_type,
    CASE 
        WHEN lower(decoded_log:from::string) = lower('0x8fb66F38cF86A3d5e8768f8F1754A24A6c661Fb8') 
        THEN TRY_CAST(decoded_log:value::string AS NUMBER)
        ELSE TRY_CAST(decoded_log:value::string AS NUMBER) * 0.8
    END as amount_raw,
    (CASE 
        WHEN lower(decoded_log:from::string) = lower('0x8fb66F38cF86A3d5e8768f8F1754A24A6c661Fb8') 
        THEN TRY_CAST(decoded_log:value::string AS NUMBER)
        ELSE TRY_CAST(decoded_log:value::string AS NUMBER) * 0.8
    END) / pow(10, COALESCE(p.decimals, 18)) as amount_native,
    (CASE 
        WHEN lower(decoded_log:from::string) = lower('0x8fb66F38cF86A3d5e8768f8F1754A24A6c661Fb8') 
        THEN TRY_CAST(decoded_log:value::string AS NUMBER)
        ELSE TRY_CAST(decoded_log:value::string AS NUMBER) * 0.8
    END) / pow(10, COALESCE(p.decimals, 18)) * COALESCE(p.price, 0) as amount_usd
FROM {{ ref('fact_ethereum_decoded_events') }} e
LEFT JOIN {{ source("ETHEREUM_FLIPSIDE_PRICE", "ez_prices_hourly") }} p 
    ON lower(p.token_address) = lower('0x9D65fF81a3c488d585bBfb0Bfe3c7707c7917f54') 
    AND p.hour = DATE_TRUNC('hour', e.block_timestamp)
WHERE 
    lower(e.contract_address) = lower('0x9D65fF81a3c488d585bBfb0Bfe3c7707c7917f54') -- SSV token
    AND e.event_name = 'Transfer'
    AND lower(decoded_log:to::string) = lower('0xd1208cC82765aA4dc696117D26f37388B6Dcb6D5') -- SSV treasury
    AND e.decoded_log_status = true
    AND e.block_timestamp >= '2024-03-13'
    AND TRY_CAST(decoded_log:value::string AS NUMBER) > 0
    
    {% if is_incremental() %}
    AND e.block_timestamp > (SELECT dateadd('day', -3, MAX(block_timestamp)) FROM {{ this }})
    {% endif %}