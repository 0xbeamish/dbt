-- fact_etherfi_cash_cashbacks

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
    'CASHBACKS' as fee_source,
    'ether.fi Cash Cashbacks' as revenue_source,
    'supply_side_revenue' as revenue_type,
    cashback_usd as amount_raw, -- Cashback paid to cardholders
    cashback_usd as amount_native, -- USD values, no conversion needed
    cashback_usd as amount_usd
FROM {{ ref('fact_etherfi_card_data') }}
WHERE cashback_usd > 0