{{
    config(
        materialized="view",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_aave_deposits_borrows_lender_revenue",
    )
}}

with base as (
        SELECT * FROM {{ref("fact_aave_v3_arbitrum_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v2_avalanche_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_avalanche_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_base_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_bsc_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v2_ethereum_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_ethereum_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_gnosis_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_optimism_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v2_polygon_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_polygon_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_plasma_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_linea_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_aptos_deposits_borrows_lender_revenue")}}
)
select
     date
    , token_address
    , chain
    , app
    , underlying_token_price
    , borrows
    , borrows_usd
    , supply
    , supply_usd
    , deposit_revenue
    , deposit_revenue_nominal
    , variable_borrow_fees
    , variable_borrow_fees_nominal
    , stable_borrow_fees
    , stable_borrow_fees_nominal
    , interest_rate_fees_nominal
    , interest_rate_fees
    , reserve_factor_revenue_nominal
    , reserve_factor_revenue
    , daily_liquidity_rate
    , daily_borrow_rate
    , stable_borrow_rate
    , liquidity_apy
    , variable_borrow_apy
    , stable_borrow_apy
from base
