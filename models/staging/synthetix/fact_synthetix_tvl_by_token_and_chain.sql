{{
    config(
        materialized='table',
        snowflake_warehouse='SYNTHETIX',
        database='SYNTHETIX',
        schema='raw',
        alias='fact_synthetix_tvl_by_chain_and_token'
    )
}}

with all_tvl_by_chain_and_token as (
    SELECT * FROM {{ ref('fact_synthetix_ethereum_tvl') }}
    UNION ALL
    SELECT * FROM {{ ref('fact_synthetix_optimism_tvl') }}
)
, coingecko_prices as (
    ({{get_multiple_coingecko_price_with_latest("ethereum")}})
    UNION ALL
    ({{get_multiple_coingecko_price_with_latest("optimism")}})
)

select
    base.date
    , base.contract_address
    , cg.symbol
    , base.address
    , base.balance_raw
    , base.balance_native
    , base.price
    , base.balance
    , base.artemis_application_id
    , base.type
    , base.chain
    , base.unique_id
from all_tvl_by_chain_and_token base
left join coingecko_prices cg using (date, contract_address)