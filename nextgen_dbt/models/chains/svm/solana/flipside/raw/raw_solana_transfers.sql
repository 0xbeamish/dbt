{{ config(
    alias="fact_transfers",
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
    tx_id::varchar(16777216) as tx_id,
    index::number(38,0) as index,
    tx_from::varchar(16777216) as tx_from,
    tx_to::varchar(16777216) as tx_to,
    amount::float as amount,
    mint::varchar(16777216) as mint,
    fact_transfers_id::varchar(32) as fact_transfers_id,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("SOLANA_FLIPSIDE", "fact_transfers") }}
