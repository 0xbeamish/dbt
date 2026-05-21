{{
    config(
        materialized="view",
        snowflake_warehouse="STELLAR",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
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
from {{ ref("fact_stellar_stablecoin_balances") }}