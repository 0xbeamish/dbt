{{
    config(
        materialized='table',
        snowflake_warehouse='MAPLE',
        database='MAPLE',
        schema='core',
        tags=["ez_metrics"],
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
final as (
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

SELECT * FROM final
