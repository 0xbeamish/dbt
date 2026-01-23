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

, date_spine as (
    SELECT date_spine.date, dimensions.token
    FROM {{ ref('dim_date_spine') }} date_spine
    CROSS JOIN (SELECT DISTINCT UPPER(COALESCE(symbol, 'Other')) as token FROM justlend_key_lending_metrics) dimensions
    WHERE date_spine.date >= (SELECT MIN(date) FROM justlend_key_lending_metrics)
)

SELECT
    date_spine.date
    , date_spine.token

    -- Standardized metrics

    -- Lending
    , justlend_key_lending_metrics.outstanding_supply AS lending_loans
    , justlend_key_lending_metrics.outstanding_supply_nominal AS lending_loans_native
    , justlend_key_lending_metrics.net_deposits AS lending_deposits
    , justlend_key_lending_metrics.net_deposits_nominal AS lending_deposits_native
    , justlend_key_lending_metrics.tvl
    , justlend_key_lending_metrics.tvl_nominal AS tvl_native

FROM date_spine
LEFT JOIN justlend_key_lending_metrics
    ON date_spine.date = justlend_key_lending_metrics.date
    AND date_spine.token = UPPER(COALESCE(justlend_key_lending_metrics.symbol, 'Other'))
