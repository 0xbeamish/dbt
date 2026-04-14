{{config(materialized="table", snowflake_warehouse="SQUADS")}}

select
    date,
    product,
    count(distinct squad_address) as usdc_accounts
from {{ref("fact_squads_stablecoin_balances")}}
where stablecoin_supply > 0 and symbol = 'USDC'
group by 1, 2