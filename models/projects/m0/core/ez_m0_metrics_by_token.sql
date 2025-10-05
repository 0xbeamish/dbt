{{
    config(
        materialized="table",
        snowflake_warehouse="M0",
        database="m0",
        schema="core",
        tags=["ez_metrics"],
        alias="ez_metrics_by_token"
    )
}}

select 
    date
    , name as token
    , absolute_amount as curculating_supply
    , yield_to_maturity as yield
from {{ ref("fact_m0_onchain_collateral")}}
where date < to_date(sysdate())
union all
select 
    date
    , replace(name, '-', ' to ') as token
    , absolute_amount as curculating_supply
    , average_yield_to_maturity as yield
from {{ ref("fact_m0_treasury_collateral")}}
where date < to_date(sysdate())