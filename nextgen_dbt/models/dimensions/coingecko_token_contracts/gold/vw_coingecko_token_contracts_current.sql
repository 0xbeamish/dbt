{{ config(
    alias="vw_coingecko_token_contracts_current",
    materialized="view",
    database="GOLD",
    schema="COINGECKO_TOKEN_CONTRACTS",
    snowflake_warehouse='NEXT_GEN_XL'
) }}

{#
    GOLD VIEW — current slice of `gold_coingecko_token_contracts`. Equivalent to
    `WHERE is_current = true` but exposed as a stable view so consumers don't need
    to remember the filter. Mirrors `vw_evm_decoded_events_current` from core/evm.
#}

select
    artemis_coingecko_contract_id,
    coingecko_token_id,
    chain,
    contract_address,
    token_symbol,
    decimals,
    effective_start_ts,
    effective_end_ts,
    source_system,
    ingested_at,
    change_id,
    coingecko_contract_sk,
    attribute_hash
from {{ ref('gold_coingecko_token_contracts') }}
where is_current = true
