{{ config(
    alias="fact_token_daily_balances",
    materialized="view",
    database="RAW",
    schema="SOLANA",
    group="solana"
) }}

{# RAW layer: View over Flipside CORE.fact_token_daily_balances.
   No filtering — all rows pass through. Provider abstraction only. #}

select
    balance_date::date as block_date,
    account::varchar as address,
    mint::varchar as contract_address,
    amount::float as balance_raw,
    owner::varchar as owner_address,
    balance_changed_on_date::boolean as balance_changed_on_date,
    fact_token_daily_balances_id::varchar as source_unique_id,
    'flipside' as source_system
from {{ source("SOLANA_FLIPSIDE", "fact_token_daily_balances") }}
