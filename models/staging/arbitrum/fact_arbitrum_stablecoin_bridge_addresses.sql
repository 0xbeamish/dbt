{{ config(materialized="table") }}
-- Premint addresses for ethereum are representative of USDT that has been bridged to other L2s
select contract_address, premint_address
from
    (
        values
            -- USDC
            --  Hypercore Bridge
            (
                '0xaf88d065e77c8cc2239327c5edb3a432268e5831',
                '0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'
            )
    ) as results(contract_address, premint_address)
