{{
    config(
        materialized='table',
        snowflake_warehouse='MAPLE',
        database='MAPLE',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_pool'
    )
}}

with fees as (
    SELECT
        date,
        pool_name,
        SUM(COALESCE(interest_fee, 0)) AS interest_fee,
        SUM(COALESCE(platform_management_fee, 0)) AS platform_management_fee,
        SUM(COALESCE(delegate_management_fee, 0)) AS delegate_management_fee,
        SUM(COALESCE(platform_service_fee, 0)) AS platform_service_fee,
        SUM(COALESCE(delegate_service_fee, 0)) AS delegate_service_fee,
        SUM(COALESCE(interest_fee, 0)) + SUM(COALESCE(platform_management_fee, 0)) + SUM(COALESCE(delegate_management_fee, 0)) + SUM(COALESCE(platform_service_fee, 0)) + SUM(COALESCE(delegate_service_fee, 0)) AS fees
    FROM {{ ref('fact_maple_fees') }}
    GROUP BY 1, 2
)
, tvl as (
    SELECT
        date,
        pool_name,
        -- SUM(tvl_native) AS tvl_native,
        SUM(tvl) AS tvl,
        SUM(outstanding_supply) AS outstanding_supply
    FROM {{ ref('fact_maple_agg_tvl') }}
    GROUP BY 1, 2
)
, revenues as (
    SELECT
        date,
        pool_name,
        SUM(revenue) AS revenue
    FROM {{ ref('fact_maple_revenue') }}
    GROUP BY 1, 2
)
, usage_ratios as (
    SELECT
        date,
        pool_name,
        AVG(utilization) AS utilization_ratio, 
        AVG(capital_efficiency) AS capital_efficiency,
        AVG(xirr_30day) AS apy_30day,
        AVG(xirr_7day) AS apy_7day
    FROM {{ ref('fact_maple_usage_ratios') }}
    GROUP BY 1, 2
)
, deposits as (
    SELECT
        date
        , pool_name
        , AVG(deposit) AS mean_deposit
        , AVG(withdrawal) AS mean_withdrawal
        , MEDIAN(deposit) AS median_deposit
        , MEDIAN(withdrawal) AS median_withdrawal
    FROM {{ ref('fact_maple_net_deposits') }}
    GROUP BY 1, 2
)
, date_pool_spine as (
    SELECT DISTINCT 
        date
        , pool_name
    from {{ ref('dim_date_spine') }}
    CROSS JOIN (
                SELECT distinct pool_name from fees
                UNION
                SELECT distinct pool_name from tvl
                UNION
                SELECT distinct pool_name from revenues
                UNION
                SELECT distinct pool_name from usage_ratios
                UNION
                SELECT distinct pool_name from deposits
                )
    where date >= '2020-03-01' and date < to_date(sysdate())
)
SELECT
    dps.date,
    dps.pool_name,
    COALESCE(fees.interest_fee, 0) as interest_fee,
    COALESCE(fees.platform_management_fee, 0) as platform_management_fee,
    COALESCE(fees.delegate_management_fee, 0) as delegate_management_fee,
    COALESCE(fees.platform_service_fee, 0) as platform_service_fee,
    COALESCE(fees.delegate_service_fee, 0) as delegate_service_fee,
    COALESCE(fees.fees, 0) as fees,
    COALESCE(fees.delegate_management_fee, 0) + COALESCE(fees.delegate_service_fee, 0) AS other_fee_allocation,
    COALESCE(fees.platform_management_fee, 0) + COALESCE(fees.platform_service_fee, 0) AS treasury_fee_allocation,
    COALESCE(fees.interest_fee, 0) AS lp_fee_allocation,
    COALESCE(tvl.tvl, 0) as tvl,
    COALESCE(tvl.outstanding_supply, 0) as outstanding_supply,
    COALESCE(revenues.revenue, 0) as revenue,
    LAST_VALUE(usage_ratios.utilization_ratio) IGNORE NULLS OVER (
        PARTITION BY dps.pool_name
        ORDER BY dps.date
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) as utilization_ratio,
    LAST_VALUE(usage_ratios.capital_efficiency) IGNORE NULLS OVER (
        PARTITION BY dps.pool_name
        ORDER BY dps.date
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) as capital_efficiency,
    LAST_VALUE(usage_ratios.apy_30day) IGNORE NULLS OVER (
        PARTITION BY dps.pool_name
        ORDER BY dps.date
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) as apy_30day,
    LAST_VALUE(usage_ratios.apy_7day) IGNORE NULLS OVER (
        PARTITION BY dps.pool_name
        ORDER BY dps.date
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) as apy_7day,
    COALESCE(deposits.mean_deposit, 0) as mean_deposit,
    COALESCE(deposits.mean_withdrawal, 0) as mean_withdrawal,
    COALESCE(deposits.median_deposit, 0) as median_deposit,
    COALESCE(deposits.median_withdrawal, 0) as median_withdrawal
FROM
    date_pool_spine dps
LEFT JOIN fees ON dps.date = fees.date AND dps.pool_name = fees.pool_name
LEFT JOIN tvl ON dps.date = tvl.date AND dps.pool_name = tvl.pool_name
LEFT JOIN revenues ON dps.date = revenues.date AND dps.pool_name = revenues.pool_name
LEFT JOIN usage_ratios ON dps.date = usage_ratios.date AND dps.pool_name = usage_ratios.pool_name
LEFT JOIN deposits ON dps.date = deposits.date AND dps.pool_name = deposits.pool_name
WHERE {{ filter_null_metrics(['fees', 'tvl', 'revenues', 'usage_ratios', 'deposits']) }}