-- fact_etherfi_obol_revenue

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
    lower('0x0B010000b7624eb9B3DfBC279673C76E9D29D5F7') as contract_address, -- OBOL token
    'STAKING_REWARDS' as fee_source,
    'OBOL Validator Rewards' as revenue_source,
    'protocol_revenue' as revenue_type,
    TRY_CAST(decoded_log:value::string AS NUMBER) as amount_raw,
    TRY_CAST(decoded_log:value::string AS NUMBER) / pow(10, COALESCE(p.decimals, 18)) as amount_native,
    TRY_CAST(decoded_log:value::string AS NUMBER) / pow(10, COALESCE(p.decimals, 18)) * COALESCE(p.price, 0) as amount_usd
FROM {{ ref('fact_ethereum_decoded_events') }} e
LEFT JOIN {{ source("ETHEREUM_FLIPSIDE_PRICE", "ez_prices_hourly") }} p 
    ON lower(p.token_address) = lower('0x0B010000b7624eb9B3DfBC279673C76E9D29D5F7') 
    AND p.hour = DATE_TRUNC('hour', e.block_timestamp)
WHERE 
    lower(e.contract_address) = lower('0x0B010000b7624eb9B3DfBC279673C76E9D29D5F7') -- OBOL token
    AND e.event_name = 'Transfer'
    AND lower(decoded_log:to::string) = lower('0x0c83EAe1FE72c390A02E426572854931EefF93BA') -- EtherFi treasury
    AND e.decoded_log_status = true
    AND e.block_timestamp >= '2024-03-13'
    AND TRY_CAST(decoded_log:value::string AS NUMBER) > 0
    
    {% if is_incremental() %}
    AND e.block_timestamp > (SELECT dateadd('day', -3, MAX(block_timestamp)) FROM {{ this }})
    {% endif %}