{{ config(
    alias="fact_transactions",
    materialized="view",
    database="RAW",
    schema="SOLANA",
    group="solana"
) }}

{# RAW layer: View over Flipside CORE.fact_transactions.
   No filtering — all rows pass through. Provider abstraction only. #}

select
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    block_id::number(38,0) as block_number,
    tx_id::varchar as tx_hash,
    signers::variant as signers,
    fee::float as fee,
    succeeded::boolean as succeeded,
    units_consumed::number(38,0) as units_consumed,
    units_limit::number(38,0) as units_limit,
    tx_size::number(38,0) as tx_size,
    tx_index::number(38,0) as transaction_index,
    fact_transactions_id::varchar as source_unique_id,
    'flipside' as source_system
from {{ source("SOLANA_FLIPSIDE", "fact_transactions") }}
