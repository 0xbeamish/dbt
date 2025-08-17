{{
    config(
        materialized="table",
        unique_key="date",
        snowflake_warehouse="RAYDIUM",
        database="raydium",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

SELECT
    date
    , 'solana' as chain

    -- Standardized Metrics

    -- Usage Data
    , spot_dau
    , spot_txns
    , spot_volume
    , tvl

    -- Fee Data
    , spot_fees
    , pool_creation_fees
    , fees

    -- Fee Allocation
    , buyback_fee_allocation
    , treasury_fee_allocation
    , service_fee_allocation
    , buybacks
    , buyback_native

FROM
    {{ ref("ez_raydium_metrics") }}
