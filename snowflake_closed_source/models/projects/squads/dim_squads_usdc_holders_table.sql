{{config(materialized="table", snowflake_warehouse="SQUADS")}}

with
usdc_accounts as (
    select
        squad_address
        , vault_address
        , coalesce(sum(stablecoin_supply_native), 0) as usdc_supply
    from {{ref("fact_squads_stablecoin_balances")}}
    where symbol = 'USDC' and date = last_day(dateadd(month, -1, to_date(sysdate())))
    group by squad_address, vault_address
)
, has_held_usdc as (
    select
        squad_address
        , vault_address
        , case
            when max(stablecoin_supply_native) > 0 then true
            else false
          end as has_held_usdc
    from {{ref("fact_squads_stablecoin_balances")}}
    where date <= last_day(dateadd(month, -1, to_date(sysdate())))
        and date >= date_trunc('month', dateadd(month, -1, to_date(sysdate())))
        and symbol = 'USDC'
    group by squad_address, vault_address
)
select
    squad_address as vault_address
    , vault_address as wallet_address
    , coalesce(usdc_supply, 0) as usdc_supply
    , has_held_usdc
from usdc_accounts
full outer join has_held_usdc using (squad_address, vault_address)
where has_held_usdc or usdc_supply <> 0
order by usdc_supply desc
