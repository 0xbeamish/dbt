{{
    config(
        materialized="table",
        snowflake_warehouse="SEI",
    )
}}
-- NOTE: IBC contract removed - Sei no longer uses Cosmos/IBC, only EVM.
select contract_address
from
    (
        values
        -- EVM token contracts
            ('0x9151434b16b9763660705744891fA906F660EcC5'),
            ('0xff12470a969Dd362EB6595FFB44C82c959Fe9ACc'),
            ('0xe15fC38F6D8c56aF07bbCBe3BAf5708A2Bf42392')
    ) as results(contract_address)