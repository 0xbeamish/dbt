{{ config(
    alias="fact_blocks",
    materialized="view",
    database="RAW",
    schema="SOLANA",
    group="solana"
) }}

{# RAW layer: View over Flipside CORE.fact_blocks.
   No filtering — all rows pass through. Provider abstraction only. #}

select
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    block_id::number(38,0) as block_number,
    block_hash::varchar as block_hash,
    previous_block_hash::varchar as parent_block_hash,
    network_fee::float as network_fee,
    fact_blocks_id::varchar as source_unique_id,
    'flipside' as source_system
from {{ source("SOLANA_FLIPSIDE", "fact_blocks") }}
