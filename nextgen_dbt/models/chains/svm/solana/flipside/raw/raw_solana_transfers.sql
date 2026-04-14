{{ config(
    alias="fact_transfers",
    materialized="view",
    database="RAW",
    schema="SOLANA",
    group="solana"
) }}

{# RAW layer: View over Flipside source with explicit column selection and renaming.
   No filtering — all rows pass through. Provider abstraction only. #}

select
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    block_id::number(38,0) as block_number,
    tx_id::varchar as tx_hash,
    index::number(38,0) as transfer_index,
    tx_from::varchar as from_address,
    tx_to::varchar as to_address,
    amount::float as amount,
    mint::varchar as contract_address,
    fact_transfers_id::varchar as source_unique_id,
    'flipside' as source_system
from {{ source("SOLANA_FLIPSIDE", "fact_transfers") }}
