{{ config(
    alias="fact_sol_daily_balances",
    materialized="view",
    database="RAW",
    schema="SOLANA",
    group="solana",
    snowflake_warehouse='SOLANA'
) }}

{# RAW layer: 1:1 view over Flipside's fact_sol_daily_balances (native SOL
   daily balances per account). Type casting only — no renaming, no filtering,
   exact mirror of source schema. Alias keeps Flipside's source name for 1:1
   traceability; model name renamed `raw_solana_native_balances` for clarity
   ("native" = SOL, distinct from SPL token balances).

   TODO: Not consumed in Phase 1. We currently compute stablecoin address
   balances via raw_solana_token_daily_balances filtered to stablecoin mints
   (in bronze_solana_stablecoin_address_balances). When we expand to all token balances
   on Solana, we'll need this table for native SOL balances — same pattern
   as EVM where native + token balances are combined. A bronze consumer will
   need to filter/materialize this very large source appropriately. #}

select
    balance_date::date as balance_date,
    account::varchar(16777216) as account,
    amount::float as amount,
    last_balance_change::date as last_balance_change,
    balance_changed_on_date::boolean as balance_changed_on_date,
    sol_daily_balances_id::varchar(32) as sol_daily_balances_id,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("SOLANA_FLIPSIDE", "fact_sol_daily_balances") }}
