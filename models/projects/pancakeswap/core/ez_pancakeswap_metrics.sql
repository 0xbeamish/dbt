{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date"],
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        on_schema_change="append_new_columns",
        full_refresh=var("full_refresh", false),
        snowflake_warehouse="PANCAKESWAP_SM",
        database="pancakeswap",
        schema="core",
        alias="ez_metrics",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", none) %}

with 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2021-04-23' AND date < TO_DATE(SYSDATE())
    )

    , trading_volume_pool AS (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_pancakeswap_v2_arbitrum_trading_vol_fees_traders_by_pool"),
                    ref("fact_pancakeswap_v2_base_trading_vol_fees_traders_by_pool"),
                    ref("fact_pancakeswap_v2_bsc_trading_vol_fees_traders_by_pool"),
                    ref("fact_pancakeswap_v2_ethereum_trading_vol_fees_traders_by_pool"),
                    ref("fact_pancakeswap_v3_arbitrum_trading_vol_fees_traders_by_pool"),
                    ref("fact_pancakeswap_v3_base_trading_vol_fees_traders_by_pool"),
                    ref("fact_pancakeswap_v3_bsc_trading_vol_fees_traders_by_pool"),
                    ref("fact_pancakeswap_v3_ethereum_trading_vol_fees_traders_by_pool"),
                ],
            )
        }}
    )
    , trading_volume AS (
        SELECT
            trading_volume_pool.date
            , SUM(trading_volume_pool.trading_volume) AS trading_volume
            , SUM(trading_volume_pool.trading_fees) AS trading_fees
            , SUM(trading_volume_pool.unique_traders) AS unique_traders
            , SUM(trading_volume_pool.gas_cost_native) AS gas_cost_native
            , SUM(trading_volume_pool.gas_cost_usd) AS gas_cost_usd
        FROM trading_volume_pool
        WHERE trading_volume_pool.trading_volume BETWEEN 0 AND 100000000000
        GROUP BY trading_volume_pool.date
    )
    , tvl_by_pool AS (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_pancakeswap_v2_arbitrum_tvl_by_pool"),
                    ref("fact_pancakeswap_v2_base_tvl_by_pool"),
                    ref("fact_pancakeswap_v2_bsc_tvl_by_pool"),
                    ref("fact_pancakeswap_v2_ethereum_tvl_by_pool"),
                    ref("fact_pancakeswap_v3_arbitrum_tvl_by_pool"),
                    ref("fact_pancakeswap_v3_base_tvl_by_pool"),
                    ref("fact_pancakeswap_v3_bsc_tvl_by_pool"),
                    ref("fact_pancakeswap_v3_ethereum_tvl_by_pool"),
                ],
            )
        }}
    )
    , tvl AS (
        SELECT
            tvl_by_pool.date
            , SUM(tvl_by_pool.tvl) AS tvl
        FROM tvl_by_pool
        GROUP BY tvl_by_pool.date
    )
    , token_incentives AS (
        SELECT
            date
            , SUM(amount_usd) AS token_incentives_usd
        FROM {{ ref('fact_pancakeswap_token_incentives') }}
        GROUP BY date
    )
    , fees_revenue AS (
        SELECT
            block_timestamp::date AS date
            , COUNT(*) AS spot_txns
            , SUM(trading_fees) AS fees
        -- This distribution is outlined here https://docs.pancakeswap.finance/products/pancakeswap-exchange/pancakeswap-pools
        -- veCAKE distribution available in this archived blog post https://archive.is/5FshN#selection-283.0-283.10, ended with CAKE tokenomics 3.0
            , CASE 
                WHEN block_timestamp::date between '2023-07-30' AND '2025-04-23'
                THEN 0.05
                ELSE 0
            END AS ve_cake_allocation_pct
            , SUM(
                CASE
                    WHEN fee_percent = 0.0001 THEN trading_fees * 0.67
                    WHEN fee_percent = 0.0005 THEN trading_fees * 0.66
                    WHEN fee_percent = 0.0025 THEN trading_fees * 0.68
                    WHEN fee_percent = 0.01 THEN trading_fees * 0.68
                END
            ) AS service_fee_allocation 
            , SUM(
                CASE
                    WHEN fee_percent = 0.0001 THEN trading_fees * (0.15 - ve_cake_allocation_pct)
                    WHEN fee_percent = 0.0005 THEN trading_fees * (0.15 - ve_cake_allocation_pct)
                    WHEN fee_percent = 0.0025 THEN trading_fees * 0.23
                    WHEN fee_percent = 0.01 THEN trading_fees * 0.23 
                END
            ) AS burned_fee_allocation 
            , SUM(
                CASE
                    WHEN fee_percent = 0.0001 THEN trading_fees * 0.18
                    WHEN fee_percent = 0.0005 THEN trading_fees * 0.19
                    WHEN fee_percent = 0.0025 THEN trading_fees * 0.09
                    WHEN fee_percent = 0.01 THEN trading_fees * 0.09
                END
            ) AS treasury_fee_allocation
            , SUM(
                CASE
                    WHEN fee_percent = 0.0001 THEN trading_fees * ve_cake_allocation_pct
                    WHEN fee_percent = 0.0005 THEN trading_fees * ve_cake_allocation_pct
                END
            ) AS ve_cake_fee_allocation
        FROM {{ ref('ez_pancakeswap_dex_swaps') }}
        GROUP BY date
    )
    , supply_data AS (
        SELECT
            date
            , total_supply AS total_supply_native
            , issued_supply AS issued_supply_native
            , circulating_supply AS circulating_supply_native
        FROM {{ ref('fact_pancakeswap_supply_data') }}
    )

select
    date_spine.date
    , 'pancakeswap' AS artemis_id

    --Usage Data
    , trading_volume.unique_traders AS spot_dau
    , trading_volume.unique_traders AS dau
    , tvl.tvl
    , trading_volume.trading_volume AS spot_volume
    , trading_volume.gas_cost_native AS gas_cost_native
    , trading_volume.gas_cost_usd AS gas_cost
    , fees_revenue.spot_txns
    , fees_revenue.spot_txns as txns

    --Fee Data
    , fees_revenue.fees AS spot_fees
    , fees_revenue.fees AS fees

    --Fee Allocation
    , fees_revenue.service_fee_allocation AS lp_fee_allocation
    , fees_revenue.burned_fee_allocation
    , fees_revenue.treasury_fee_allocation AS foundation_fee_allocation
    , fees_revenue.ve_cake_fee_allocation AS ve_cake_fee_allocation

    --Financial Statements
    , COALESCE(fees_revenue.burned_fee_allocation, 0) + COALESCE(fees_revenue.treasury_fee_allocation, 0) + COALESCE(fees_revenue.ve_cake_fee_allocation, 0) AS revenue
    , COALESCE(fees_revenue.burned_fee_allocation, 0) + COALESCE(fees_revenue.treasury_fee_allocation, 0) AS passive_revenue
    , COALESCE(fees_revenue.ve_cake_fee_allocation, 0) AS active_revenue
    , COALESCE(token_incentives.token_incentives_usd, 0) AS token_incentives
    , COALESCE(revenue, 0) - COALESCE(token_incentives, 0) AS earnings

    -- Supply Data
    , supply_data.total_supply_native
    , supply_data.issued_supply_native as outstanding_supply_native
    , supply_data.circulating_supply_native


    -- Bespoke Metrics
    , CASE WHEN tvl.tvl = 0 THEN 0 ELSE trading_volume.trading_volume / tvl.tvl END AS capital_efficiency

    -- Timestamp columns
    , to_timestamp_ntz(current_timestamp()) AS created_on
    , to_timestamp_ntz(current_timestamp()) AS modified_on
FROM date_spine
LEFT JOIN tvl USING (date)
LEFT JOIN trading_volume USING (date)
LEFT JOIN token_incentives USING (date)
LEFT JOIN fees_revenue USING (date) 
LEFT JOIN supply_data USING (date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())