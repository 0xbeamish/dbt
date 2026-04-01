{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLEND",
        database="hyperlend",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH
    hyperlend_metrics AS (
        SELECT
            date
            , artemis_id
            , lending_loans
            , lending_deposits
            , lending_loan_capacity
            , lending_tvl
            , tvl
            , lending_liquidations
            , lending_liquidation_bonus
            , lending_interest_fees
            , liquidation_fees
            , reserve_factor_fees
            , fees
            , revenue
        FROM {{ ref("ez_hyperlend_metrics") }}
    )
    , date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(date) FROM hyperlend_metrics)
            AND date < TO_DATE(SYSDATE())
    )

SELECT
    date_spine.date
    , hyperlend_metrics.artemis_id
    , 'hyperevm' AS chain
    , hyperlend_metrics.lending_loans
    , hyperlend_metrics.lending_deposits
    , hyperlend_metrics.lending_loan_capacity
    , hyperlend_metrics.lending_tvl
    , hyperlend_metrics.tvl
    , hyperlend_metrics.lending_liquidations
    , hyperlend_metrics.lending_liquidation_bonus
    , hyperlend_metrics.lending_interest_fees
    , hyperlend_metrics.liquidation_fees
    , hyperlend_metrics.reserve_factor_fees
    , hyperlend_metrics.fees
    , hyperlend_metrics.revenue
FROM date_spine
LEFT JOIN hyperlend_metrics USING (date)
