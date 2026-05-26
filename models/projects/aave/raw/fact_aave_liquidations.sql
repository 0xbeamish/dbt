{{
    config(
        meta={"share_view_name": "fact_aave_liquidations"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized="view",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

with base as (
    select * from {{ref("fact_aave_v3_arbitrum_liquidation_revenue")}}
    union all
    select * from {{ref("fact_aave_v2_avalanche_liquidation_revenue")}}
    union all
    select * from {{ref("fact_aave_v3_avalanche_liquidation_revenue")}}
    union all
    select * from {{ref("fact_aave_v3_base_liquidation_revenue")}}
    union all
    select * from {{ref("fact_aave_v3_bsc_liquidation_revenue")}}
    union all
    select * from {{ref("fact_aave_v2_ethereum_liquidation_revenue")}}
    union all
    select * from {{ref("fact_aave_v3_ethereum_liquidation_revenue")}}
    union all
    select * from {{ref("fact_aave_v3_optimism_liquidation_revenue")}}
    union all
    select * from {{ref("fact_aave_v2_polygon_liquidation_revenue")}}
    union all
    select * from {{ref("fact_aave_v3_polygon_liquidation_revenue")}}
    union all
    select * from {{ref("fact_aave_v3_plasma_liquidation_revenue")}}
    union all
    select * from {{ref("fact_aave_v3_linea_liquidation_revenue")}}
    union all
    select * from {{ref("fact_aave_v3_mantle_liquidation_revenue")}}
)
select
    date
    , chain
    , protocol
    , block_timestamp
    , tx_hash
    , event_index
    , liquidator
    , user
    , collateral_asset
    , liquidated_collateral_amount_native as liquidated_collateral_amount_raw
    , liquidated_collateral_amount_nominal as liquidated_collateral_amount_native
    , liquidated_collateral_amount_usd as liquidated_collateral_amount
    , debt_asset
    , debt_to_cover_native as debt_to_cover_raw
    , debt_to_cover_nominal as debt_to_cover_native
    , debt_to_cover_usd as debt_to_cover

    -- Configuration parameters
    , protocol_fee_decimal
    , liquidation_bonus_decimal

    -- Liquidation bonus calculations using the math: b = (e - e / (1 + x))
    , liquidation_bonus_nominal as liquidation_bonus_native
    , liquidation_bonus_usd as liquidation_bonus

    -- Protocol fee calculations: b2 = b * y
    , protocol_fee_nominal as protocol_fee_native
    , protocol_fee_usd as protocol_fee

    -- Additional vital metrics
    , gross_liquidation_profit
    , liquidator_net_bonus_usd as liquidator_net_bonus
    , actual_collateral_liquidated_nominal as actual_collateral_liquidated_native
    , actual_collateral_liquidated_usd as actual_collateral_liquidated
FROM base
