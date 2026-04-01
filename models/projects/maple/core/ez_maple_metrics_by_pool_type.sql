{{
    config(
        materialized='table',
        snowflake_warehouse='MAPLE',
        database='MAPLE',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_pool_type'
    )
}}

with pools as (
    SELECT
        pool_name,
        CASE
            WHEN pool_name = 'Syrup USDC' THEN 'Syrup USDC'
            WHEN pool_name = 'Syrup USDT' THEN 'Syrup USDT'
            WHEN pool_name = 'OTC' THEN 'Off-Chain'
            ELSE 'Corporate Loans'
        END AS pool_type
    FROM {{ ref('ez_maple_metrics_by_pool') }}
    GROUP BY 1,2
),
maple_data as (
    SELECT
        e.date,
        p.pool_type,
        SUM(e.interest_fee) AS interest_fee,
        SUM(e.platform_management_fee) AS platform_management_fee,
        SUM(e.delegate_management_fee) AS delegate_management_fee,
        SUM(e.platform_service_fee) AS platform_service_fee,
        SUM(e.delegate_service_fee) AS delegate_service_fee,
        SUM(e.fees) AS fees,
        SUM(e.other_fee_allocation) AS other_fee_allocation,
        SUM(e.treasury_fee_allocation) AS treasury_fee_allocation,
        SUM(e.lp_fee_allocation) AS lp_fee_allocation,
        SUM(e.tvl) AS tvl,
        SUM(e.outstanding_supply) AS outstanding_supply,
        SUM(e.revenue) AS revenue,
        AVG(e.utilization_ratio) AS utilization_ratio,
        AVG(e.capital_efficiency) AS capital_efficiency,
        AVG(e.apy_30day) AS apy_30day,
        AVG(e.apy_7day) AS apy_7day,
        AVG(e.mean_deposit) AS mean_deposit,
        AVG(e.mean_withdrawal) AS mean_withdrawal,
        AVG(e.median_deposit) AS median_deposit,
        AVG(e.median_withdrawal) AS median_withdrawal
    FROM {{ ref('ez_maple_metrics_by_pool') }} e
    JOIN pools p USING (pool_name)
    GROUP BY 1,2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['maple_data'], column_name='pool_type') }}
)

SELECT
    date_spine.date,
    date_spine.pool_type,
    maple_data.interest_fee,
    maple_data.platform_management_fee,
    maple_data.delegate_management_fee,
    maple_data.platform_service_fee,
    maple_data.delegate_service_fee,
    maple_data.fees,
    maple_data.other_fee_allocation,
    maple_data.treasury_fee_allocation,
    maple_data.lp_fee_allocation,
    maple_data.tvl,
    maple_data.outstanding_supply,
    maple_data.revenue,
    maple_data.utilization_ratio,
    maple_data.capital_efficiency,
    maple_data.apy_30day,
    maple_data.apy_7day,
    maple_data.mean_deposit,
    maple_data.mean_withdrawal,
    maple_data.median_deposit,
    maple_data.median_withdrawal
FROM date_spine
LEFT JOIN maple_data
    ON date_spine.date = maple_data.date
    AND date_spine.pool_type = maple_data.pool_type
WHERE {{ filter_null_metrics(['maple_data']) }}
