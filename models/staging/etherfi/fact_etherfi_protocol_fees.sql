-- fact_etherfi_protocol_fees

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
    lower('0x35fA164735182de50811E8e2E824cFb9B6118ac2') as contract_address, -- eETH (mapped from liquidity pool)
    'STAKING_REWARDS' as fee_source,
    'Staking Protocol Fees' as revenue_source,
    'protocol_revenue' as revenue_type,
    TRY_CAST(decoded_log:protocolFees::string AS NUMBER) as amount_raw,
    TRY_CAST(decoded_log:protocolFees::string AS NUMBER) / pow(10, COALESCE(p.decimals, 18)) as amount_native,
    TRY_CAST(decoded_log:protocolFees::string AS NUMBER) / pow(10, COALESCE(p.decimals, 18)) * COALESCE(p.price, 0) as amount_usd
FROM {{ ref('fact_ethereum_decoded_events') }} e
LEFT JOIN {{ source("ETHEREUM_FLIPSIDE_PRICE", "ez_prices_hourly") }} p 
    ON lower(p.token_address) = lower('0x35fA164735182de50811E8e2E824cFb9B6118ac2') 
    AND p.hour = DATE_TRUNC('hour', e.block_timestamp)
WHERE 
    lower(e.contract_address) = lower('0x308861A430be4cce5502d0A12724771Fc6DaF216') -- LIQUIDITY_POOL
    AND e.event_name = 'ProtocolFeePaid'
    AND e.decoded_log_status = true
    AND e.block_timestamp >= '2024-03-13'
    AND TRY_CAST(decoded_log:protocolFees::string AS NUMBER) > 0
    
    {% if is_incremental() %}
    AND e.block_timestamp > (SELECT dateadd('day', -3, MAX(block_timestamp)) FROM {{ this }})
    {% endif %}