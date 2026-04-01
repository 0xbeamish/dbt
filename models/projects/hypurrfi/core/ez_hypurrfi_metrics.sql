{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPURRFI",
        database="RESULTS",
        schema="EZ_METRICS",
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
        WHERE date >= '2025-03-22' AND date < to_date(sysdate())
    )
    , hypurrfi_key_lending_metrics AS (
        SELECT
            date
            , SUM(borrows_usd) as outstanding_supply
            , SUM(supply_usd) as net_deposits
            , net_deposits - outstanding_supply as tvl
            , SUM(deposit_revenue) as supply_side_deposit_revenue
            , SUM(interest_rate_fees) as interest_rate_fees
            , SUM(reserve_factor_revenue) as reserve_factor_revenue
        FROM {{ref("fact_hypurrfi_hyperevm_deposits_borrows_lender_revenue")}}
        GROUP BY 1
    )
    , hypurrfi_liquidation_data as(
        SELECT
            date
            , SUM(protocol_fee_usd) AS liquidation_fee
            , SUM(liquidation_bonus_usd) AS liquidation_bonus
            , SUM(liquidated_collateral_amount_usd) AS liquidations
        FROM {{ref("fact_hypurrfi_hyperevm_liquidation_revenue")}}
        GROUP BY 1
    )

SELECT
    date_spine.date
    , 'hypurrfi' AS artemis_id

    -- Standardized Metrics

    -- Usage Data
    , hypurrfi_key_lending_metrics.outstanding_supply AS lending_loans
    , hypurrfi_key_lending_metrics.net_deposits AS lending_deposits
    , hypurrfi_key_lending_metrics.outstanding_supply + hypurrfi_key_lending_metrics.tvl AS lending_loan_capacity
    , hypurrfi_key_lending_metrics.tvl AS lending_tvl
    , hypurrfi_key_lending_metrics.tvl AS tvl
    , hypurrfi_liquidation_data.liquidations AS lending_liquidations
    , hypurrfi_liquidation_data.liquidation_bonus AS lending_liquidation_bonus

    -- Fee Data
    , hypurrfi_key_lending_metrics.interest_rate_fees AS lending_interest_fees
    , hypurrfi_key_lending_metrics.supply_side_deposit_revenue AS deposit_fees
    , hypurrfi_liquidation_data.liquidation_fee AS liquidation_fees
    , hypurrfi_key_lending_metrics.reserve_factor_revenue AS reserve_factor_fees
    , COALESCE(hypurrfi_key_lending_metrics.interest_rate_fees, 0)
        + COALESCE(hypurrfi_liquidation_data.liquidation_bonus, 0)
        AS fees

    -- Financial Statements
    , COALESCE(hypurrfi_key_lending_metrics.reserve_factor_revenue, 0) + coalesce(hypurrfi_liquidation_data.liquidation_fee, 0) AS revenue

    -- timestamp columns
    , sysdate() AS created_on
    , sysdate() AS modified_on
FROM date_spine
LEFT JOIN hypurrfi_key_lending_metrics USING (date)
LEFT JOIN hypurrfi_liquidation_data USING (date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < to_date(sysdate())
