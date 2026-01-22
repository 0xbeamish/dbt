{{
    config(
        materialized="table",
        snowflake_warehouse="JUSTLEND",
        database="justlend",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics"],
    )
}}

WITH justlend_key_lending_metrics AS (
    SELECT
        date
        , underlying_token AS symbol
        , SUM(borrows) AS outstanding_supply_nominal
        , SUM(borrows_usd) AS outstanding_supply
        , SUM(supply) AS net_deposits_nominal
        , SUM(supply_usd) AS net_deposits
        , COALESCE(net_deposits_nominal, 0) - COALESCE(outstanding_supply_nominal, 0) AS tvl_nominal
        , COALESCE(net_deposits, 0) - COALESCE(outstanding_supply, 0) AS tvl
    FROM {{ ref("fact_justlend_tron_lending_daily") }}
    GROUP BY 1, 2
)

SELECT
    date
    , UPPER(COALESCE(symbol, 'Other')) AS token

    -- Standardized metrics

    -- Lending
    , outstanding_supply AS lending_loans
    , outstanding_supply_nominal AS lending_loans_native
    , net_deposits AS lending_deposits
    , net_deposits_nominal AS lending_deposits_native
    , tvl
    , tvl_nominal AS tvl_native

FROM justlend_key_lending_metrics
WHERE date < TO_DATE(SYSDATE())
