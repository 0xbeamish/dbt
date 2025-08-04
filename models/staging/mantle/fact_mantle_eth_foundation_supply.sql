{{
    config(
        materialized="table",
        snowflake_warehouse="MANTLE",
    )
}}

with contract_addresses as (
    select address from (
        values
            ('0x78605Df79524164911C144801f41e9811B7DB73D'),   -- Mantle Treasury L1
            ('0xCa264A4Adf80d3c390233de135468A914f99B6a5'),   -- Mantle Treasury L1 - SC
            ('0xf0e91a74cb053d79b39837E1cfba947D0c98dd93'),   -- Mantle Treasury L1 - O
            ('0x1a743BD810dde05fa897Ec41FE4D42068F7fD6b2'),   -- Mantle Treasury L1 - E
            ('0x164Cf077D3004bC1f26E7A46Ad8fA54df4449E3F'),   -- Mantle Treasury L1 - RB
            ('0xA5b79541548ef2D48921F63ca72e4954e50a4a74'),   -- Mantle Treasury L1 - LP
            ('0x34cAfA03D9750124102059eE35619A9C5D5aF7df')    -- Mantle Treasury L1 - FF
    ) as t(address)
)
select
    date
    , address
    , balance_native
    , balance
from {{ ref('fact_mantle_eth_supply_from_balances') }}
where lower(address) in (select lower(address) from contract_addresses)