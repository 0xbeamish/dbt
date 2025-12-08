{{
    config(
        materialized="table",
        snowflake_warehouse="KAMINO",
        database="kamino",
        schema="core",
        alias="ez_metrics_by_chain"
    )
}}

with 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine")}}
        WHERE date >= '2023-11-01' AND date < to_date(sysdate())
    )
    , lending_metrics AS (
        SELECT 
            date, 
            sum(borrow_tvl) as borrow_tvl
            , sum(deposit_tvl) as deposit_tvl
            , sum(tvl) as tvl
            -- , sum(daily_interest_accrued) as interest_accrued
        FROM {{ ref("agg_kamino_metrics_by_token_daily") }}
        GROUP BY date
    )
    , klend_fees_and_revenue AS (
       SELECT 
            date, 
            klend_fees_usd AS fees, 
            klend_revenue_usd AS revenue
        FROM {{ ref("fact_kamino_fees_and_revenues") }}
    )
    , kamino_transactions AS (    
        SELECT 
            date, 
            tx_count AS txn, 
            dau
        FROM {{ ref("dim_kamino_transactions") }}
    )

    SELECT
        date_spine.date
        , 'kamino' AS artemis_id
        , 'solana' AS chain

        -- Usage Data
        , kamino_transactions.dau AS lending_dau
        , kamino_transactions.dau
        , kamino_transactions.txn AS lending_txns
        , kamino_transactions.txn AS txns
        , lending_metrics.deposit_tvl AS lending_deposits
        , lending_metrics.borrow_tvl AS lending_loans
        , lending_metrics.tvl AS tvl

        -- Fee Data
        , klend_fees_and_revenue.fees AS lending_fees
        , klend_fees_and_revenue.fees

        -- Financial Statements
        , klend_fees_and_revenue.revenue as passive_revenue
        , klend_fees_and_revenue.revenue
    FROM date_spine
    LEFT JOIN lending_metrics USING (date)
    LEFT JOIN klend_fees_and_revenue USING (date)
    LEFT JOIN kamino_transactions USING (date)
