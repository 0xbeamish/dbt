{{
    config(
        materialized="table",
        snowflake_warehouse="SQUADS",
        database="squads",
        schema="core",
        alias="ez_metrics_by_product"
    )
}}
with
supply_by_product as (
    select
        date
        , case when product = 'SA' then 'SAP' else product end as product
        , usdc_supply
        , earn_usdc_supply
        , lending_loans
        , lending_deposits
    from {{ref("fact_squads_usdc_supply_by_product")}}
)
, usdc_accounts_by_product as (
    select
        date
        , case when product = 'SA' then 'SAP' else product end as product
        , usdc_accounts
    from {{ref("fact_squads_usdc_accounts_by_product")}}
)
select
    supply_by_product.date
    , supply_by_product.product
    , supply_by_product.usdc_supply
    , supply_by_product.earn_usdc_supply
    , supply_by_product.lending_loans
    , supply_by_product.lending_deposits
    , usdc_accounts_by_product.usdc_accounts -- NULL when product has no token account holders (e.g. earn/lending-only products)
from supply_by_product
left join usdc_accounts_by_product using (date, product)
where date < to_date(sysdate())
