{{
    config(
        materialized="table",
        unique_key="date",
        snowflake_warehouse="RAYDIUM",
        database="raydium",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with raydium_data as (
    SELECT
        date
        , spot_dau
        , spot_txns
        , spot_volume
        , tvl
        , spot_fees
        , pool_creation_fees
        , fees
        , buyback_fee_allocation
        , treasury_fee_allocation
        , service_fee_allocation
        , buybacks
        , buyback_native
    FROM
        {{ ref("ez_raydium_metrics") }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['raydium_data']) }}
)

SELECT
    date_spine.date
    , 'solana' as chain

    -- Standardized Metrics

    -- Usage Data
    , raydium_data.spot_dau
    , raydium_data.spot_txns
    , raydium_data.spot_volume
    , raydium_data.tvl

    -- Fee Data
    , raydium_data.spot_fees
    , raydium_data.pool_creation_fees
    , raydium_data.fees

    -- Fee Allocation
    , raydium_data.buyback_fee_allocation
    , raydium_data.treasury_fee_allocation
    , raydium_data.service_fee_allocation
    , raydium_data.buybacks
    , raydium_data.buyback_native

FROM date_spine
LEFT JOIN raydium_data using (date)
