{{ config(materialized="table") }}
select premint_address
from
    (
        values
            ('0x0000000000000000000000000000000000000000')
    ) as results(premint_address)
where 1=0
