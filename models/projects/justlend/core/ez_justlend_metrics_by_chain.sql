{{
    config(
        snowflake_warehouse="JUSTLEND",
        database="justlend",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with justlend_data as (
    SELECT
        date
        , artemis_id
        , lending_loans
        , lending_deposits
        , lending_loan_capacity
        , lending_tvl
        , tvl
    FROM {{ ref("ez_justlend_metrics") }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['justlend_data']) }}
)

SELECT
    date_spine.date
    , justlend_data.artemis_id
    , 'tron' AS chain
    , justlend_data.lending_loans
    , justlend_data.lending_deposits
    , justlend_data.lending_loan_capacity
    , justlend_data.lending_tvl
    , justlend_data.tvl
FROM date_spine
LEFT JOIN justlend_data using (date)