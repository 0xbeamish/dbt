{{ config(materialized="table", snowflake_warehouse='NEXTGEN_PROVENANCE_MEDIUM') }}

-- Provenance markers tracked by the stablecoin pipeline.
-- contract_address is the cosmos-sdk denom (e.g. uylds.fcc), not a hex address.
-- coingecko_id is null for YLDS (not listed; price comes from
-- fact_provenance_token_nav instead).
-- escrow_address is the marker module's account that holds coin between
-- mint and distribution / between deposit and burn. Deterministic from
-- denom: bech32("pb", SHA256("marker/<denom>")[:20]) per x/marker/types/key.go.
-- Verified empirically against EventMarkerAdd.address from chain history.
select symbol, contract_address, num_decimals, coingecko_id, initial_supply, escrow_address
from
    (
        values
            ('YLDS', 'uylds.fcc', 6, null, 0, 'pb1y65reayayr4285ajlsltc8c8csvjcp5jlmys2f')
    ) as results(symbol, contract_address, num_decimals, coingecko_id, initial_supply, escrow_address)
