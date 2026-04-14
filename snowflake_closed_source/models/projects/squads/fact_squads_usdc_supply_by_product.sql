{{config(materialized="table", snowflake_warehouse="SQUADS")}}
-- balances broken out by squads product and coorporate vaults
with
corporate_treasury as (
    select token_account
    from {{ref("dim_squad_token_accounts")}}
    where lower(vault_address) in (
        select lower(squad_vault) from {{ref("squads_treasury_addresses")}}
    ) and token_account is not null
)
, usdc_supply_data as (
    select
        date
        , 'corporate_treasury' as product
        , sum(stablecoin_supply_native) as usdc_supply
    from {{ref("fact_squads_stablecoin_balances")}}
    where lower(address) in (select lower(token_account) from corporate_treasury)
        and symbol = 'USDC'
    group by 1
    union all
    select
        date
        , product
        , sum(stablecoin_supply_native) as usdc_supply
    from {{ref("fact_squads_stablecoin_balances")}}
    where lower(address) not in (select lower(token_account) from corporate_treasury)
        and symbol = 'USDC'
    group by 1, 2
)
, usdc_earn_data as (
    select
        date
        , 'drift' as product
        -- It is very difficult to track the yield that users generation
        -- on their position in the drift vaults. But you can assume that the
        -- yield that they have generated is any balance that is negative.
        -- (The balance/extra withdraw has to come from somewhere.)
        , sum(abs(balance_native)) as earn_usdc_supply
    from {{ref("fact_squads_forward_filled_usdc_drift_deposits")}}
    where date < to_date(sysdate())
    group by 1, 2
    union all
    -- select
    --     date
    --     , 'treasury_earn' as product
    --     , sum(balance_native) as earn_usdc_supply
    -- from {{ref("fact_squads_squsd_account_balances")}}
    -- where date < to_date(sysdate())
    -- group by 1, 2
    -- union all
    select
        date
        , 'kamino' as product
        , sum(balance) as earn_usdc_supply
    from {{ref("fact_squads_forward_filled_squads_kamino_balances")}}
    where date < to_date(sysdate())
    group by 1, 2
    union all
    select
        date
        , 'lulo' as product
        , sum(balance) as earn_usdc_supply
    from {{ref("fact_squads_forward_filled_lulo_balances")}}
    where date < to_date(sysdate())
    group by 1, 2
)
, lending_data as (
    select
        timestamp as date
        , 'kamino' as product
        , total_borrows as lending_loans
        , total_supply as lending_deposits
    from {{source("PROD", "fact_kamino_usdc_main_pool_loans_deposits")}}
    where date < to_date(sysdate())
    union all
    select
        date
        , 'drift' as product
        , borrows as lending_loans
        , deposits as lending_deposits
    from {{source("PROD", "fact_drift_usdc_deposit_borrow")}}
    where date < to_date(sysdate())
)

select
    coalesce(usdc_supply_data.date, usdc_earn_data.date, lending_data.date) as date
    , coalesce(usdc_supply_data.product, usdc_earn_data.product, lending_data.product) as product
    , usdc_supply -- NULL when product only exists in earn/lending CTEs
    , case when earn_usdc_supply < 0 then 0 else earn_usdc_supply end as earn_usdc_supply -- NULL when product has no earn positions; clamp negative to 0
    , lending_data.lending_loans -- NULL when product has no lending (only drift/kamino have lending)
    , lending_data.lending_deposits -- NULL when product has no lending
from usdc_supply_data
full outer join usdc_earn_data using (date, product)
full outer join lending_data using (date, product)
where date < to_date(sysdate())
