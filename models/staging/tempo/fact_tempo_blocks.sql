{{ config(materialized="view", snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL')) }}

select
    block_number
    , block_timestamp
    , block_hash
    , transaction_count
    , size
    , miner
    , extra_data
    , parent_hash
    , gas_used
    , gas_limit
    , base_fee_per_gas
    , nonce
    , receipts_root
    , state_root
    , transactions_root
    , logs_bloom
from {{ source("GOLD_TEMPO", "FACT_BLOCKS") }}
