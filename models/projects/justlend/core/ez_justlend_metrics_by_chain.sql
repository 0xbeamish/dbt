{{
    config(
        snowflake_warehouse="JUSTLEND",
        database="justlend",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

SELECT
    date
    , artemis_id
    , 'tron' AS chain
    , lending_loans
    , lending_deposits
    , lending_loan_capacity
    , lending_tvl
    , tvl
FROM {{ ref("ez_justlend_metrics") }}
WHERE date < to_date(sysdate())