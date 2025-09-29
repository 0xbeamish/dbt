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
    
    , kamino_tvl AS (
        SELECT 
            date, 
            sum(usd_balance) AS tvl
        FROM {{ ref("fact_kamino_tvl") }}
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
        , kamino_tvl.tvl AS lending_deposits
        , kamino_tvl.tvl 

        -- Fee Data
        , klend_fees_and_revenue.fees AS lending_fees
        , klend_fees_and_revenue.fees

        -- Financial Statements
        , klend_fees_and_revenue.revenue as passive_revenue
        , klend_fees_and_revenue.revenue
    FROM date_spine
    LEFT JOIN kamino_tvl USING (date)
    LEFT JOIN klend_fees_and_revenue USING (date)
    LEFT JOIN kamino_transactions USING (date)
