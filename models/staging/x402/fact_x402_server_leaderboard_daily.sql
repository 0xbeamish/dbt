{{
    config(
        materialized="table",
        snowflake_warehouse="X402",
        cluster_by=["sort_order"]
    )
}}

WITH server_url_stats AS (
    SELECT 
        date,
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
        AND date = DATEADD('day', -1, CURRENT_DATE())
    GROUP BY date, 
        CASE 
            WHEN server_url LIKE 'https://%' OR server_url LIKE 'http://%' THEN server_url
            ELSE 'https://' || server_url
        END
),
all_servers AS (
    SELECT 
        date,
        server_url,
        pct_gamed_txns,
        pct_gamed_volume,
        real_txns,
        real_volume,
        real_avg_txn_size,
        unique_buyers as buyers
    FROM server_url_stats
    WHERE server_url IS NOT NULL AND real_volume > 0
),
total_stats AS (
    SELECT
        date,
        SUM(fraud_flag) / COUNT(*) AS pct_gamed_txns,
        SUM(CASE WHEN fraud_flag = 1 THEN amount_usd ELSE 0 END)
            / NULLIF(SUM(amount_usd), 0) AS pct_gamed_volume,
        SUM(CASE WHEN fraud_flag = 0 THEN 1 ELSE 0 END) AS real_txns,
        SUM(CASE WHEN fraud_flag = 0 THEN amount_usd ELSE 0 END) AS real_volume,
        SUM(CASE WHEN fraud_flag = 0 THEN amount_usd ELSE 0 END) 
            / NULLIF(SUM(CASE WHEN fraud_flag = 0 THEN 1 ELSE 0 END), 0) AS real_avg_txn_size,
        COUNT(DISTINCT buyer_address) AS unique_buyers
    FROM {{ ref('fact_x402_all_txns') }}
    WHERE date = DATEADD('day', -1, CURRENT_DATE())
    GROUP BY date
)
SELECT
    CONCAT(DATE(date), '|', server_url) AS unique_id,
    DATE(date) AS date,
    server_url,
    pct_gamed_txns,
    pct_gamed_volume,
    real_txns,
    real_volume,
    real_avg_txn_size,
    buyers,
    sort_order
FROM (
    SELECT
        date,
        server_url,
        pct_gamed_txns,
        pct_gamed_volume,
        real_txns,
        real_volume,
        real_avg_txn_size,
        buyers,
        ROW_NUMBER() OVER (ORDER BY real_volume DESC) AS sort_order
    FROM all_servers

    UNION ALL

    SELECT 
        date,
        'TOTAL' AS server_url,
        pct_gamed_txns,
        pct_gamed_volume,
        real_txns,
        real_volume,
        real_avg_txn_size,
        unique_buyers as buyers,
        999999 AS sort_order
    FROM total_stats
)
ORDER BY sort_order
