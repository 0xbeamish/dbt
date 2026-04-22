{{ config(severity='error') }}

-- Layer A.2 — `gold_coingecko_token_contracts` contains ERC-20-style hex contracts ONLY.
-- NO ':native' / ':gas' CAIP-style synthetic strings, and no NULL addresses.
-- F3 puts native coins in the daily fact (joined through gold_chains_metadata.gas_token_coingecko_id),
-- not in this contracts dim. If this test returns rows, a silver-layer derivation branch
-- accidentally shipped native rows into the contracts path — bug.

select
    coingecko_token_id,
    chain,
    contract_address,
    source_system,
    effective_start_ts
from {{ ref('gold_coingecko_token_contracts') }}
where contract_address is null
   or contract_address = ''
   or contract_address ilike '%:native'
   or contract_address ilike '%:gas'
