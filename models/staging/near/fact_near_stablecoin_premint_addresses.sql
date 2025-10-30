{{ config(materialized="table") }}
-- Premint addresses for ethereum are representative of USDT that has been bridged to other L2s
select contract_address, premint_address
from
    (
        values
            -- Un-released Supply 
            (
                'usdt.tether-token.near',
                'tether-treasury.near'
            )
    ) as results(contract_address, premint_address)