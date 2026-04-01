{{
    config(
        materialized="incremental",
        unique_key=["date", "user_category"],
        database="tron",
        schema="core",
        alias="ez_metrics_by_user_category",
        snowflake_warehouse="TRON_LG",
        tags=["ai_agent_enabled", "production"]
    )
}}

-- First, create a CTE to identify DAU categories based on daily transaction count
WITH user_daily_activity AS (
    SELECT
        block_timestamp::date as date,
        from_address as user_address,
        COUNT(*) as daily_tx_count,
        SUM(amount_native) as daily_volume,
        AVG(amount_native) as avg_tx_size
    FROM {{ ref("fact_tron_token_transfers") }}
    WHERE contract_address IN ('TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t', 'TEkxiTehnzSmSe2XqrBj4w32RUN966rdz8', 'TThzxNRLrW2Brp9DcTQU8i4Wd9udCWEdZ3',
                              'TKHuVq1oKVruCGLvqVexFs6dawKv6fQgFs', 'TXDk8mbtRbXeYuMNS83CfKPaYYT8XWv9Hz', 'TUpMhErZL2fhh4sVNULAbNKLokS4GjC1F4',
                              'TMwFHYXLJaRUPeW6421aqXL4ZEzPRFGkGT')
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
    GROUP BY 1, 2
)

 -- Categorize users based on their daily transaction count
, user_categories AS (
    SELECT
        *,
        CASE
            WHEN daily_tx_count = 1 THEN 'single_tx_users'
            WHEN daily_tx_count BETWEEN 2 AND 5 THEN 'low_activity_users'
            WHEN daily_tx_count BETWEEN 6 AND 20 THEN 'medium_activity_users'
            WHEN daily_tx_count BETWEEN 21 AND 100 THEN 'high_activity_users'
            ELSE 'very_high_activity'
        END as user_category
    FROM user_daily_activity
)

--select * from user_categories limit 100;

-- Now calculate metrics by DAU category
SELECT
    u.date,
    u.user_category,
    COUNT(DISTINCT u.user_address) as dau,
    COUNT(*) as txns,
    SUM(tx.tx_fee) as fees
FROM user_categories u
LEFT JOIN {{ ref("fact_tron_transactions_v2") }} tx
    on tx.block_timestamp::date = u.date and tx.from_address = u.user_address
{% if is_incremental() %}
    where u.date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
GROUP BY 1, 2
ORDER BY 1 DESC, 2
