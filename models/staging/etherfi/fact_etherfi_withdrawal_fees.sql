-- fact_etherfi_withdrawal_fees

{{
    config(
        materialized="incremental",
        unique_key=["transaction_hash", "event_index"],
        snowflake_warehouse="ETHERFI",
    )
}}

-- Track transfers associated with HandledRemainderOfClaimedWithdrawRequests events
SELECT 
    block_timestamp,
    transaction_hash,
    event_index,
    block_number,
    lower('0x35fA164735182de50811E8e2E824cFb9B6118ac2') as contract_address, -- eETH
    'DEPOSIT_WITHDRAW_FEES' as fee_source,
    'eETH Withdrawal Fees' as revenue_source,
    'protocol_revenue' as revenue_type,
    TRY_CAST(decoded_log:value::string AS NUMBER) as amount_raw,
    TRY_CAST(decoded_log:value::string AS NUMBER) / pow(10, COALESCE(p.decimals, 18)) as amount_native,
    TRY_CAST(decoded_log:value::string AS NUMBER) / pow(10, COALESCE(p.decimals, 18)) * COALESCE(p.price, 0) as amount_usd
FROM {{ ref('fact_ethereum_decoded_events') }} e
LEFT JOIN {{ source("ETHEREUM_FLIPSIDE_PRICE", "ez_prices_hourly") }} p 
    ON lower(p.token_address) = lower('0x35fA164735182de50811E8e2E824cFb9B6118ac2') 
    AND p.hour = DATE_TRUNC('hour', e.block_timestamp)
WHERE 
    lower(e.contract_address) = lower('0x35fA164735182de50811E8e2E824cFb9B6118ac2') -- eETH
    AND e.event_name = 'Transfer'
    AND lower(decoded_log:from::string) = lower('0x7d5706f6ef3F89B3951E23e557CDFBC3239D4E2c') -- withdrawal_from
    AND lower(decoded_log:to::string) = lower('0x2f5301a3D59388c509C65f8698f521377D41Fd0F') -- withdrawal_to
    AND e.decoded_log_status = true
    AND e.block_timestamp >= '2024-03-13'
    AND TRY_CAST(decoded_log:value::string AS NUMBER) > 0
    
    {% if is_incremental() %}
    AND e.block_timestamp > (SELECT MAX(block_timestamp) FROM {{ this }})
    {% endif %}