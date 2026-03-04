{{
    config(
        materialized="view",
        snowflake_warehouse="PLASMA",
        database="plasma",
        schema="raw",
        alias="ez_stablecoin_balances",
    )
}}

select
    date
    , chain
    , address
    , contract_address
    , symbol
    , stablecoin_supply_native
    , stablecoin_supply
    , unique_id
from {{ ref("fact_plasma_stablecoin_balances") }}