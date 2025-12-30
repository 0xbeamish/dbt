{{ config(materialized="view", snowflake_warehouse="EULER") }}

with daily as (
    select date, chain, vault_address, borrow_apr as borrow_apy, supplier_apr as supply_apy
    from {{ ref("fact_euler_ethereum_rpc_data") }} -- Change this
)
select
    date, chain, vault_address, borrow_apy, supply_apy,
    exp(avg(ln(1 + borrow_apy)) over (partition by chain, vault_address order by date rows between 6 preceding and current row)) - 1 as borrow_apy_7d,
    exp(avg(ln(1 + supply_apy)) over (partition by chain, vault_address order by date rows between 6 preceding and current row)) - 1 as supply_apy_7d,
    exp(avg(ln(1 + borrow_apy)) over (partition by chain, vault_address order by date rows between 29 preceding and current row)) - 1 as borrow_apy_30d,
    exp(avg(ln(1 + supply_apy)) over (partition by chain, vault_address order by date rows between 29 preceding and current row)) - 1 as supply_apy_30d
from daily
