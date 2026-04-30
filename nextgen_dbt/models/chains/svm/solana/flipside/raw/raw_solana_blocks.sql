{{ config(
    alias="fact_blocks",
    materialized="view",
    database="RAW",
    schema="SOLANA",
    group="solana",
    snowflake_warehouse='SOLANA'
) }}

{# RAW layer: 1:1 view over Flipside source with type casting only.
   No renaming, no filtering — exact mirror of source schema. #}

select
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    block_id::number(38,0) as block_id,
    block_hash::varchar(16777216) as block_hash,
    previous_block_hash::varchar(16777216) as previous_block_hash,
    fact_blocks_id::varchar(32) as fact_blocks_id,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("SOLANA_FLIPSIDE", "fact_blocks") }}
