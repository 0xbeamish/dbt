{{
    config(
        snowflake_warehouse="HYPURRFI",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        tags=["ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

SELECT
    date
    , artemis_id
    , 'hyperevm' AS chain
    , lending_loans
    , lending_deposits
    , lending_loan_capacity
    , lending_tvl
    , tvl
    , lending_liquidations
    , lending_liquidation_bonus
    , lending_interest_fees
    , deposit_fees
    , liquidation_fees
    , reserve_factor_fees
    , fees
    , revenue
FROM {{ ref("ez_hypurrfi_metrics") }}

