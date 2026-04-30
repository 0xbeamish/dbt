-- fact_etherfi_cash_transaction_fees

{{
    config(
        materialized="table",
        snowflake_warehouse='ETHERFI'
    )
}}

SELECT
    date as block_timestamp,
    NULL as transaction_hash,
    NULL as event_index,
    NULL as block_number,
    lower('0x0000000000000000000000000000000000000001') as contract_address, -- USD placeholder
    'CASH_TRANSACTION_FEES' as fee_source,
    'ether.fi Cash Transaction Fees' as revenue_source,
    'protocol_revenue' as revenue_type,
    spend_usd * 0.0138 as amount_raw, -- 1.38% fee on card spending
    spend_usd * 0.0138 as amount_native, -- USD values, no conversion needed
    spend_usd * 0.0138 as amount_usd
FROM {{ ref('fact_etherfi_card_data') }}
WHERE spend_usd > 0