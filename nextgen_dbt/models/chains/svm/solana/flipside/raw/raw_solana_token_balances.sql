{{ config(
    alias="fact_token_balances",
    materialized="view",
    database="RAW",
    schema="SOLANA",
    group="solana",
    snowflake_warehouse='SOLANA'
) }}

{# RAW layer: 1:1 view over Flipside SOLANA_FLIPSIDE.CORE.FACT_TOKEN_BALANCES.
   Per-tx post-tx balance snapshots (authoritative SPL program state).
   One row per (tx, touched token account). Used by bronze address-balance
   model to compute end-of-day snapshots via QUALIFY last-per-day. #}

select
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    block_timestamp::date              as block_date,
    block_id::number(38, 0)            as block_id,
    tx_id::varchar                     as tx_id,
    tx_index::number(38, 0)            as tx_index,
    succeeded::boolean                 as succeeded,
    account_address::varchar           as account_address,
    mint::varchar                      as mint,
    owner::varchar                     as owner,
    pre_balance::float                 as pre_balance,
    balance::float                     as balance,
    fact_token_balances_id::varchar    as fact_token_balances_id,
    current_timestamp::timestamp_ntz   as ingested_at,
    current_timestamp::timestamp_ntz   as updated_at
from {{ source("SOLANA_FLIPSIDE", "fact_token_balances") }}
