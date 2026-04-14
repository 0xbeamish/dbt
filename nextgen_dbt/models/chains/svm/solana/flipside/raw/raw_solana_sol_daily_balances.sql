{{ config(
    alias="fact_sol_daily_balances",
    materialized="view",
    database="RAW",
    schema="SOLANA",
    group="solana"
) }}

{# RAW layer: View over Flipside CORE.fact_sol_daily_balances.
   No filtering — all rows pass through. Provider abstraction only.
   TODO: Future use for native SOL balance tracking. #}

select
    balance_date::date as block_date,
    account::varchar as address,
    amount::float as balance_raw,
    balance_changed_on_date::boolean as balance_changed_on_date,
    fact_sol_daily_balances_id::varchar as source_unique_id,
    'flipside' as source_system
from {{ source("SOLANA_FLIPSIDE", "fact_sol_daily_balances") }}
