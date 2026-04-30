{{ config(
    alias="fact_events",
    materialized="view",
    database="RAW",
    schema="SOLANA",
    group="solana",
    snowflake_warehouse='SOLANA'
) }}

{# RAW layer: 1:1 view over Flipside source with type casting only.
   No renaming, no filtering — exact mirror of source schema.
   ~375M rows/day. Used by Bronze for native SOL transfers (System Program)
   and future protocol event processing. #}

select
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    block_id::number(38,0) as block_id,
    tx_id::varchar(16777216) as tx_id,
    signers::variant as signers,
    succeeded::boolean as succeeded,
    index::number(38,0) as index,
    event_type::varchar(16777216) as event_type,
    program_id::varchar(16777216) as program_id,
    instruction::variant as instruction,
    inner_instruction::variant as inner_instruction,
    fact_events_id::varchar(32) as fact_events_id,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("SOLANA_FLIPSIDE", "fact_events") }}
