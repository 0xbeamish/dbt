{{
    config(
        materialized="view",
        snowflake_warehouse="OPTIMISM",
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
from {{ ref("fact_optimism_stablecoin_balances") }}