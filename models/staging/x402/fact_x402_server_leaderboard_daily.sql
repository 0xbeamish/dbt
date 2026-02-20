{{
    config(
        materialized="table",
        snowflake_warehouse="X402_SM",
        cluster_by=["sort_order"]
    )
}}

WITH server_url_stats AS (
    SELECT 
        CASE 
            WHEN server_url LIKE 'https://%' OR server_url LIKE 'http://%' THEN server_url
            ELSE 'https://' || server_url
        END AS server_url,
        COUNT(*) AS txns,
        SUM(fraud_flag) / COUNT(*) AS pct_gamed_txns,
        SUM(amount_usd) AS volume,
        SUM(CASE WHEN fraud_flag = 1 THEN amount_usd ELSE 0 END)
            / NULLIF(SUM(amount_usd), 0) AS pct_gamed_volume,
        SUM(amount_usd) / NULLIF(COUNT(*), 0) AS avg_txn_size,
        -- Real transactions and volume (non-fraud)
        SUM(CASE WHEN fraud_flag = 0 THEN 1 ELSE 0 END) AS real_txns,
        SUM(CASE WHEN fraud_flag = 0 THEN amount_usd ELSE 0 END) AS real_volume,
        SUM(CASE WHEN fraud_flag = 0 THEN amount_usd ELSE 0 END) 
            / NULLIF(SUM(CASE WHEN fraud_flag = 0 THEN 1 ELSE 0 END), 0) AS real_avg_txn_size,
        COUNT(DISTINCT buyer_address) AS unique_buyers
    FROM {{ ref('fact_x402_all_txns') }}
    WHERE server_url IS NOT NULL
        AND facilitator_name != 'other'  -- Exclude unlabeled facilitators
        AND date >= DATEADD('day', -30, CURRENT_DATE())
        AND date < CURRENT_DATE()
    GROUP BY 
        CASE 
            WHEN server_url LIKE 'https://%' OR server_url LIKE 'http://%' THEN server_url
            ELSE 'https://' || server_url
        END
),
all_servers AS (
    SELECT 
        server_url,
        pct_gamed_txns,
        pct_gamed_volume,
        real_txns,
        real_volume,
        real_avg_txn_size,
        unique_buyers as buyers
    FROM server_url_stats
    WHERE server_url IS NOT NULL AND real_volume > 0
)
SELECT
    -- Date when this data was run/processed (not the transaction date)
    TO_DATE(CURRENT_DATE()) AS date,
    server_url AS unique_id,
    server_url,
    pct_gamed_txns,
    pct_gamed_volume,
    real_txns,
    real_volume,
    real_avg_txn_size,
    buyers,
    ROW_NUMBER() OVER (ORDER BY real_volume DESC) AS sort_order
FROM all_servers
ORDER BY sort_order
