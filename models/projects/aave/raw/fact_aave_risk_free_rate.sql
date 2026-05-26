{{
    config(
        meta={"share_view_name": "aave_risk_free_rate"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized = 'table',
        snowflake_warehouse = 'AAVE',
        database = 'RESULTS',
        schema = 'EZ_METRICS_RAW',
    )
}}

WITH token_data AS (
    SELECT 
        date
        , token 
        , lend_apy 
        , borrow_apy 
        , lending_loans 
        , lending_deposits 
        , tvl
    FROM {{ ref('ez_aave_metrics_by_token') }}
    WHERE 1=1 
        AND token IN ('USDC', 'USDT', 'USDE', 'DAI')
        AND lend_apy IS NOT NULL
        AND borrow_apy IS NOT NULL
)

, totals AS (
    SELECT 
        date 
        , SUM(tvl) AS total_tvl
        , SUM(lending_deposits) AS total_lending_deposits
        , SUM(lending_loans) AS total_lending_loans
    FROM token_data
    GROUP BY 1
)

, joined AS (
    SELECT
        td.date 
        , td.token 
        , td.lend_apy 
        , td.borrow_apy 
        , td.lending_loans 
        , t.total_lending_loans
        , td.lend_apy * (td.lending_loans / t.total_lending_loans) AS lending_loan_weighted_lend_apy
        , td.borrow_apy * (td.lending_loans / t.total_lending_loans) AS lending_loan_weighted_borrow_apy
        , td.lending_deposits 
        , t.total_lending_deposits
        , td.lend_apy * (td.lending_deposits / t.total_lending_deposits) AS lending_deposits_weighted_lend_apy
        , td.borrow_apy * (td.lending_deposits / t.total_lending_deposits) AS lending_deposits_weighted_borrow_apy
        , td.tvl 
        , t.total_tvl
        , td.lend_apy * (td.tvl / t.total_tvl) AS tvl_weighted_lend_apy
        , td.borrow_apy * (td.tvl / t.total_tvl) AS tvl_weighted_borrow_apy
    FROM token_data td 
    LEFT JOIN totals t 
        ON td.date = t.date
)

, aggregated AS (
    SELECT 
        date 
        , SUM(lending_loan_weighted_lend_apy) AS lending_loan_weighted_lend_apy
        , SUM(lending_loan_weighted_borrow_apy) AS lending_loan_weighted_borrow_apy
        , SUM(lending_deposits_weighted_lend_apy) AS lending_deposits_weighted_lend_apy
        , SUM(lending_deposits_weighted_borrow_apy) AS lending_deposits_weighted_borrow_apy
        , SUM(tvl_weighted_lend_apy) AS tvl_weighted_lend_apy 
        , SUM(tvl_weighted_borrow_apy) AS tvl_weighted_borrow_apy
    FROM joined 
    GROUP BY 1
    ORDER BY date DESC
)

SELECT 
    date 
    , lending_loan_weighted_lend_apy
    , AVG(lending_loan_weighted_lend_apy) OVER (ORDER BY date ASC ROWS BETWEEN 7 PRECEDING AND CURRENT ROW) AS lending_loan_weighted_lend_apy_7d_avg
    , AVG(lending_loan_weighted_lend_apy) OVER (ORDER BY date ASC ROWS BETWEEN 30 PRECEDING AND CURRENT ROW) AS lending_loan_weighted_lend_apy_30d_avg
    , AVG(lending_loan_weighted_lend_apy) OVER (ORDER BY date ASC ROWS BETWEEN 90 PRECEDING AND CURRENT ROW) AS lending_loan_weighted_lend_apy_90d_avg
    , lending_loan_weighted_borrow_apy
    , AVG(lending_loan_weighted_borrow_apy) OVER (ORDER BY date ASC ROWS BETWEEN 7 PRECEDING AND CURRENT ROW) AS lending_loan_weighted_borrow_apy_7d_avg
    , AVG(lending_loan_weighted_borrow_apy) OVER (ORDER BY date ASC ROWS BETWEEN 30 PRECEDING AND CURRENT ROW) AS lending_loan_weighted_borrow_apy_30d_avg
    , AVG(lending_loan_weighted_borrow_apy) OVER (ORDER BY date ASC ROWS BETWEEN 90 PRECEDING AND CURRENT ROW) AS lending_loan_weighted_borrow_apy_90d_avg
    , lending_deposits_weighted_lend_apy
    , AVG(lending_deposits_weighted_lend_apy) OVER (ORDER BY date ASC ROWS BETWEEN 7 PRECEDING AND CURRENT ROW) AS lending_deposits_weighted_lend_apy_7d_avg
    , AVG(lending_deposits_weighted_lend_apy) OVER (ORDER BY date ASC ROWS BETWEEN 30 PRECEDING AND CURRENT ROW) AS lending_deposits_weighted_lend_apy_30d_avg
    , AVG(lending_deposits_weighted_lend_apy) OVER (ORDER BY date ASC ROWS BETWEEN 90 PRECEDING AND CURRENT ROW) AS lending_deposits_weighted_lend_apy_90d_avg
    , lending_deposits_weighted_borrow_apy
    , AVG(lending_deposits_weighted_borrow_apy) OVER (ORDER BY date ASC ROWS BETWEEN 7 PRECEDING AND CURRENT ROW) AS lending_deposits_weighted_borrow_apy_7d_avg
    , AVG(lending_deposits_weighted_borrow_apy) OVER (ORDER BY date ASC ROWS BETWEEN 30 PRECEDING AND CURRENT ROW) AS lending_deposits_weighted_borrow_apy_30d_avg
    , AVG(lending_deposits_weighted_borrow_apy) OVER (ORDER BY date ASC ROWS BETWEEN 90 PRECEDING AND CURRENT ROW) AS lending_deposits_weighted_borrow_apy_90d_avg
    , tvl_weighted_lend_apy
    , AVG(tvl_weighted_lend_apy) OVER (ORDER BY date ASC ROWS BETWEEN 7 PRECEDING AND CURRENT ROW) AS tvl_weighted_lend_apy_7d_avg
    , AVG(tvl_weighted_lend_apy) OVER (ORDER BY date ASC ROWS BETWEEN 30 PRECEDING AND CURRENT ROW) AS tvl_weighted_lend_apy_30d_avg
    , AVG(tvl_weighted_lend_apy) OVER (ORDER BY date ASC ROWS BETWEEN 90 PRECEDING AND CURRENT ROW) AS tvl_weighted_lend_apy_90d_avg
    , tvl_weighted_borrow_apy
    , AVG(tvl_weighted_borrow_apy) OVER (ORDER BY date ASC ROWS BETWEEN 7 PRECEDING AND CURRENT ROW) AS tvl_weighted_borrow_apy_7d_avg
    , AVG(tvl_weighted_borrow_apy) OVER (ORDER BY date ASC ROWS BETWEEN 30 PRECEDING AND CURRENT ROW) AS tvl_weighted_borrow_apy_30d_avg
    , AVG(tvl_weighted_borrow_apy) OVER (ORDER BY date ASC ROWS BETWEEN 90 PRECEDING AND CURRENT ROW) AS tvl_weighted_borrow_apy_90d_avg
FROM aggregated
ORDER BY date DESC
