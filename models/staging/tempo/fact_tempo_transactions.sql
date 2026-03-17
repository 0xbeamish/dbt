{{ config(materialized="view", snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL')) }}

select
    block_number
    , block_timestamp
    , transaction_hash
    , from_address
    , to_address
    , origin_function_signature
    , value
    , tx_fee
    , tx_succeeded as receipt_status
    , gas_used as receipt_gas_used
    , effective_gas_price
    , transaction_index
    , tx_type
    , gas_price
    , max_fee_per_gas
    , max_priority_fee_per_gas
    , input_data as input
from {{ source("GOLD_TEMPO", "FACT_TRANSACTIONS") }}
