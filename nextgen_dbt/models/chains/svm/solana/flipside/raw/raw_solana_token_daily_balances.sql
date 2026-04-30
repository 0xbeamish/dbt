{{ config(
    alias="fact_token_daily_balances",
    materialized="view",
    database="RAW",
    schema="SOLANA",
    group="solana",
    tags=["svm_disabled_raw"],
    snowflake_warehouse='SOLANA'
) }}

{# RAW layer: 1:1 view over Flipside source with type casting only.
   No renaming, no filtering — exact mirror of source schema.

   DEPRECATED — replaced by raw_solana_token_balances (per-tx post-balances).
   Flipside's fact_token_daily_balances is systematically incomplete: on
   2026-04-21 it omitted ~147K nonzero USDC holders totaling $1.2B (~10% of
   USDC supply). bronze_solana_stablecoin_address_balances now computes
   end-of-day state from raw_solana_token_balances via QUALIFY last-per-day.
   Retained as svm_disabled_raw for any ad-hoc consumer that still depends
   on it; remove once confirmed unused. #}

select
    balance_date::date as balance_date,
    account::varchar(16777216) as account,
    mint::varchar(16777216) as mint,
    amount::float as amount,
    owner::varchar(16777216) as owner,
    last_balance_change::date as last_balance_change,
    balance_changed_on_date::boolean as balance_changed_on_date,
    token_daily_balances_id::varchar(32) as token_daily_balances_id,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("SOLANA_FLIPSIDE", "fact_token_daily_balances") }}
