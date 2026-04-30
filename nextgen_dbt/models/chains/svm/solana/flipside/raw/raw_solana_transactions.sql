{{ config(
    alias="fact_transactions",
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
    signers::variant as signers,
    fee::float as fee,
    succeeded::boolean as succeeded,
    account_keys::variant as account_keys,
    units_consumed::number(38,0) as units_consumed,
    units_limit::number(38,0) as units_limit,
    tx_size::number(38,0) as tx_size,
    tx_index::number(38,0) as tx_index,
    fact_transactions_id::varchar(32) as fact_transactions_id,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("SOLANA_FLIPSIDE", "fact_transactions") }}
