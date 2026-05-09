{{ config(
    alias="fact_token_balances",
    materialized="view",
    database="RAW",
    schema="RIPPLE",
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    group="ripple"
) }}

{# RAW layer: 1:1 view over Sonarverse XRP BALANCES share TOKEN_BALANCES with
   type casting only. No renaming, no filtering — exact mirror of source.

   Source cardinality as of 2026-04-24: ~1.16B rows, 2013-01-03 onward.

   Grain: 1 row per trust-line balance change per ledger node. Bronze reduces
   to end-of-day snapshot via last-row-per-day window (mirrors
   bronze_solana_stablecoin_address_balances).

   Source ships BOTH raw SYMBOL (40-char hex for non-3-char tokens) and
   SYMBOL_DECODED (ASCII) — carry both through RAW for audit parity with
   PRICED_TRANSFERS.

   Source also ships triple-representation of balances:
     - BALANCE / PREVIOUS_BALANCE / DIFFERENCE            FLOAT (decimal units)
     - USD_BALANCE / USD_PREVIOUS_BALANCE / USD_DIFFERENCE FLOAT (USD notional)
     - SOURCE_BALANCE / SOURCE_PREVIOUS_BALANCE / SOURCE_DIFFERENCE  NUMBER
       (drops for XRP, ledger-native for IOU)

   DATE_CREATED / DATE_UPDATED are Sonarverse load timestamps; excluded from
   any Bronze content hash per feedback_hash_exclude_timestamps. #}

select
    ledger_index::number(38,0)              as ledger_index,
    timestamp::number(38,0)                 as timestamp,
    datetime::timestamp_ntz(0)              as datetime,
    ledger_hash::varchar                    as ledger_hash,
    transaction_hash::varchar               as transaction_hash,
    transaction_index::number(38,0)         as transaction_index,
    node_index::number(38,0)                as node_index,
    node_type::varchar                      as node_type,
    trust_line_index::varchar               as trust_line_index,
    account_address::varchar                as account_address,
    token_address::varchar                  as token_address,
    symbol::varchar                         as symbol,
    symbol_decoded::varchar                 as symbol_decoded,
    balance::float                          as balance,
    previous_balance::float                 as previous_balance,
    difference::float                       as difference,
    usd_balance::float                      as usd_balance,
    usd_previous_balance::float             as usd_previous_balance,
    usd_difference::float                   as usd_difference,
    source_previous_balance::number(38,0)   as source_previous_balance,
    source_balance::number(38,0)            as source_balance,
    source_difference::number(38,0)         as source_difference,
    date_created::timestamp_ntz(9)          as date_created,
    date_updated::timestamp_ntz(9)          as date_updated,
    current_timestamp::timestamp_ntz        as ingested_at,
    current_timestamp::timestamp_ntz        as updated_at
from {{ source("SONARX_XRP_BALANCES", "TOKEN_BALANCES") }}
