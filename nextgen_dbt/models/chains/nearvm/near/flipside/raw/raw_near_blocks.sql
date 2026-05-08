{{ config(
    alias="fact_blocks",
    materialized="view",
    database="RAW",
    schema="NEAR",
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="near"
) }}

{# RAW layer: 1:1 view over Flipside NEAR_FLIPSIDE.CORE.FACT_BLOCKS.
   Type casting only — no renaming, no filtering.
   TOTAL_SUPPLY is FLOAT in Flipside (yoctoNEAR) — keep as-is at RAW. #}

select
    block_timestamp::timestamp_ntz(9)   as block_timestamp,
    block_id::number(38,0)              as block_id,
    block_hash::varchar(16777216)       as block_hash,
    block_author::varchar(16777216)     as block_author,
    prev_hash::varchar(16777216)        as prev_hash,
    epoch_id::varchar(16777216)         as epoch_id,
    next_epoch_id::varchar(16777216)    as next_epoch_id,
    gas_price::float                    as gas_price,
    total_supply::float                 as total_supply,
    validator_reward::float             as validator_reward,
    chunks_included::number(38,0)       as chunks_included,
    latest_protocol_version::number(38,0) as latest_protocol_version,
    fact_blocks_id::varchar(32)         as fact_blocks_id,
    current_timestamp::timestamp_ntz    as ingested_at,
    current_timestamp::timestamp_ntz    as updated_at
from {{ source("NEAR_FLIPSIDE", "fact_blocks") }}
