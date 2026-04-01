{{
    config(
        materialized="table",
        snowflake_warehouse="JUSTLEND",
        database="justlend",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH justlend_key_lending_metrics AS (
    SELECT
        date
        , underlying_token AS token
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
    {{ custom_date_spine(
        ctes_list=['justlend_key_lending_metrics'],
        column_name='token'
    ) }}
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
    AND date_spine.token = UPPER(COALESCE(justlend_key_lending_metrics.token, 'Other'))
WHERE {{ filter_null_metrics(['justlend_key_lending_metrics']) }}
