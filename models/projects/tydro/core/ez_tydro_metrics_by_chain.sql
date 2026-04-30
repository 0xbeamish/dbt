{{
    config(
        materialized="table",
        snowflake_warehouse="TYDRO",
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with tydro_data as (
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
    FROM {{ ref("ez_tydro_metrics") }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['tydro_data']) }}
)

SELECT
    date_spine.date
    , tydro_data.artemis_id
    , 'ink' AS chain
    , tydro_data.lending_loans
    , tydro_data.lending_deposits
    , tydro_data.lending_loan_capacity
    , tydro_data.lending_tvl
    , tydro_data.tvl
    , tydro_data.lending_liquidations
    , tydro_data.lending_liquidation_bonus
    , tydro_data.lending_interest_fees
    , tydro_data.liquidation_fees
    , tydro_data.reserve_factor_fees
    , tydro_data.fees
    , tydro_data.revenue
FROM date_spine
LEFT JOIN tydro_data using (date)
