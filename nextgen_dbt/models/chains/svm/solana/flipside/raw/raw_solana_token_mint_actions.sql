{{ config(
    alias="fact_token_mint_actions",
    materialized="view",
    database="RAW",
    schema="SOLANA",
    group="solana"
) }}

{# RAW layer: View over Flipside DEFI.fact_token_mint_actions.
   No filtering — all rows pass through. Provider abstraction only. #}

select
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    block_id::number(38,0) as block_number,
    tx_id::varchar as tx_hash,
    index::number(38,0) as action_index,
    token_account::varchar as token_account,
    mint_amount::float as amount,
    mint::varchar as contract_address,
    mint_authority::varchar as authority,
    succeeded::boolean as succeeded,
    decimal::number(38,0) as decimals,
    fact_token_mint_actions_id::varchar as source_unique_id,
    'flipside' as source_system
from {{ source("SOLANA_FLIPSIDE_DEFI", "fact_token_mint_actions") }}
