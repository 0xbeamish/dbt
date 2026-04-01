{{
    config(
        materialized="incremental",
        snowflake_warehouse="TYDRO",
        database="tydro",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2025-10-15' AND date < to_date(sysdate())
    )
    , tydro_key_lending_metrics AS (
        SELECT
            date
            , SUM(borrows_usd) as outstanding_supply
            , SUM(supply_usd) as net_deposits
            , net_deposits - outstanding_supply as tvl
            , SUM(deposit_revenue) as supply_side_deposit_revenue
            , SUM(interest_rate_fees) as interest_rate_fees
            , SUM(reserve_factor_revenue) as reserve_factor_revenue
        FROM {{ref("fact_tydro_ink_deposits_borrows_lender_revenue")}}
        GROUP BY 1
    )
    , tydro_liquidation_data as(
        SELECT
            date
            , SUM(protocol_fee_usd) AS liquidation_fee
            , SUM(liquidation_bonus_usd) AS liquidation_bonus
            , SUM(liquidated_collateral_amount_usd) AS liquidations
        FROM {{ref("fact_tydro_ink_liquidation_revenue")}}
        GROUP BY 1
    )

SELECT
    date_spine.date
    , 'tydro' AS artemis_id

    -- Standardized Metrics

    -- Usage Data
    , tydro_key_lending_metrics.outstanding_supply AS lending_loans
    , tydro_key_lending_metrics.net_deposits AS lending_deposits
    , tydro_key_lending_metrics.outstanding_supply + tydro_key_lending_metrics.tvl AS lending_loan_capacity
    , tydro_key_lending_metrics.tvl AS lending_tvl
    , tydro_key_lending_metrics.tvl AS tvl
    , tydro_liquidation_data.liquidations AS lending_liquidations
    , tydro_liquidation_data.liquidation_bonus AS lending_liquidation_bonus

    -- Fee Data
    , tydro_key_lending_metrics.interest_rate_fees AS lending_interest_fees
    , tydro_liquidation_data.liquidation_fee AS liquidation_fees
    , tydro_key_lending_metrics.reserve_factor_revenue AS reserve_factor_fees
    , COALESCE(tydro_key_lending_metrics.interest_rate_fees, 0)
        + COALESCE(tydro_liquidation_data.liquidation_bonus, 0) -- Seen as a fee paid by the user being liquidated
        AS fees

    -- Financial Statements
    , COALESCE(tydro_key_lending_metrics.reserve_factor_revenue, 0) + coalesce(tydro_liquidation_data.liquidation_fee, 0) AS revenue

    -- timestamp columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN tydro_key_lending_metrics USING (date)
LEFT JOIN tydro_liquidation_data USING (date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < to_date(sysdate())
