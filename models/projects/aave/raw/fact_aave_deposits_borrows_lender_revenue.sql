{{
    config(
        meta={"share_view_name": "fact_aave_deposits_borrows_lender_revenue"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized="view",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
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
        -- Preserving history after deprecating Gnosis on 2/17/26.
        -- Repointed at new RESULTS.EZ_METRICS_RAW location during the
        -- <DB>.PROD_RAW retirement; requires a Snowflake clone of the legacy
        -- frozen table (enabled=false dbt model).
        SELECT * FROM RESULTS.EZ_METRICS_RAW.FACT_AAVE_V3_GNOSIS_DEPOSITS_BORROWS_LENDER_REVENUE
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
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_mantle_deposits_borrows_lender_revenue")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_horizon_ethereum_deposits_borrows_lender_revenue")}}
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
    , CASE WHEN lower(token_address) = lower('0x40D16FC0246aD3160Ccc09B8D0D3A2cD28aE6C2f')
        THEN interest_rate_fees_nominal
        ELSE reserve_factor_revenue_nominal
    END AS reserve_factor_revenue_nominal
    , CASE WHEN lower(token_address) = lower('0x40D16FC0246aD3160Ccc09B8D0D3A2cD28aE6C2f')
        THEN interest_rate_fees
        ELSE reserve_factor_revenue
    END AS reserve_factor_revenue
    , daily_liquidity_rate
    , daily_borrow_rate
    , stable_borrow_rate
    , liquidity_apy
    , variable_borrow_apy
    , stable_borrow_apy
from base
