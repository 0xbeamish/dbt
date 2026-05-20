
{{ 
    config(
        materialized='table',
        snowflake_warehouse='MAPLE',
        database='MAPLE',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_token'
    )
}}

with fees as (
    SELECT
        date
        , asset as token
        , SUM(COALESCE(interest_fee_native, 0)) AS interest_fee_native
        , SUM(COALESCE(delegate_management_fee_native, 0)) AS delegate_management_fee_native 
        , SUM(COALESCE(platform_management_fee_native, 0)) AS platform_management_fee_native 
        , SUM(COALESCE(delegate_service_fee_native, 0)) AS delegate_service_fee_native
        , SUM(COALESCE(platform_service_fee_native, 0)) AS platform_service_fee_native 
        , SUM(COALESCE(interest_fee, 0)) AS interest_fee
        , SUM(COALESCE(delegate_management_fee, 0)) AS delegate_management_fee
        , SUM(COALESCE(platform_management_fee, 0)) AS platform_management_fee
        , SUM(COALESCE(delegate_service_fee, 0)) AS delegate_service_fee
        , SUM(COALESCE(platform_service_fee, 0)) AS platform_service_fee
        , SUM(COALESCE(interest_fee_native, 0)) + SUM(COALESCE(delegate_management_fee_native, 0)) + SUM(COALESCE(platform_management_fee_native, 0)) + SUM(COALESCE(delegate_service_fee_native, 0)) + SUM(COALESCE(platform_service_fee_native, 0)) AS fees_native
        , SUM(COALESCE(interest_fee, 0)) + SUM(COALESCE(delegate_management_fee, 0)) + SUM(COALESCE(platform_management_fee, 0)) + SUM(COALESCE(delegate_service_fee, 0)) + SUM(COALESCE(platform_service_fee, 0)) AS fees
    FROM {{ ref('fact_maple_fees') }}
    GROUP BY 1, 2
)
, revenues as (
    SELECT
        date,
        token,
        SUM(revenue_native) AS revenue_native,
        SUM(revenue) AS revenue
    FROM {{ ref('fact_maple_revenue') }}
    GROUP BY 1, 2
)
, token_incentives as (
    select
        date
        , token
        , sum(incentive_native) as token_incentives_native
        , sum(incentive_usd) as token_incentives
    from {{ ref('fact_maple_token_incentives') }}
    group by 1, 2
)
-- , tvl as (
--     SELECT
--         date,
--         asset as token,
--         SUM(tvl_native) AS tvl_native
--     FROM {{ ref('fact_maple_agg_tvl') }}
--     GROUP BY 1, 2
-- )
, treasury AS (
    SELECT
        date,
        UPPER(symbol) as token,
        SUM(balance) AS treasury, 
        SUM(
            CASE WHEN LOWER(contract_address) = LOWER('0x643c4e15d7d62ad0abec4a9bd4b001aa3ef52d66') THEN balance_native
            ELSE 0
            END
        ) AS treasury_native
    FROM {{ ref('fact_maple_treasury') }}
    GROUP BY 1,2
)
, net_treasury AS (
    SELECT
        date,
        UPPER(symbol) as token,
        SUM(balance) AS net_treasury,
        SUM(balance_native) AS net_treasury_native
    FROM {{ ref('fact_maple_treasury') }}   
    WHERE LOWER(contract_address) <> LOWER('0x643c4e15d7d62ad0abec4a9bd4b001aa3ef52d66')
    GROUP BY 1,2
)
, treasury_native AS (
    SELECT
        date,
        UPPER(symbol) as token,
        SUM(balance_native) AS own_token_treasury_native,
        SUM(balance) AS own_token_treasury
    FROM {{ ref('fact_maple_treasury') }}
    WHERE LOWER(contract_address) = LOWER('0x643c4e15d7d62ad0abec4a9bd4b001aa3ef52d66')
    GROUP BY 1,2
)
, tvl as (
    SELECT
        date,
        asset as token,
        SUM(outstanding_supply) AS outstanding_supply,
        SUM(tvl) AS tvl
    FROM {{ ref('fact_maple_agg_tvl') }}
    GROUP BY 1, 2
)
, usage_ratios as (
    SELECT
        date,
        token,
        AVG(utilization) AS utilization_ratio
        , AVG(capital_efficiency) AS capital_efficiency
        , AVG(xirr_30day) AS apy_30day
        , AVG(xirr_7day) AS apy_7day
    FROM {{ ref('fact_maple_usage_ratios') }}
    GROUP BY 1, 2
)
, deposits as (
    SELECT
        date
        , token
        , AVG(deposit) AS mean_deposit
        , AVG(withdrawal) AS mean_withdrawal
        , MEDIAN(deposit) AS median_deposit
        , MEDIAN(withdrawal) AS median_withdrawal
    FROM {{ ref('fact_maple_net_deposits') }}
    GROUP BY 1, 2
)
, maple_buybacks as (
    SELECT
        date
        , 'MAPLE' as token
        , buybacks_native
    FROM {{ ref('fact_maple_buybacks') }}
)
, maple_price as (
    {{ get_coingecko_metrics('maple') }}
)
, date_token_spine as (
    SELECT
        distinct
        date
        , token
    from {{ ref('dim_date_spine') }}
    CROSS JOIN (
                SELECT distinct token from treasury
                UNION
                SELECT distinct token from net_treasury
                UNION
                SELECT distinct token from treasury_native
                UNION
                SELECT distinct token from token_incentives
                UNION
                SELECT distinct token from fees
                UNION
                SELECT distinct token from revenues
                UNION
                SELECT distinct token from tvl
                UNION
                SELECT distinct token from usage_ratios
                UNION
                SELECT distinct token from deposits
                UNION
                SELECT distinct token from maple_buybacks
                )
    where date >= '2020-03-01' and date < to_date(sysdate()) AND token is not null
)

SELECT
    dts.date
    , UPPER(dts.token) as token

    -- Standardized Metrics
    -- Native
    , COALESCE(fees.interest_fee_native, 0) as interest_fee_native
    , COALESCE(fees.delegate_management_fee_native, 0) as delegate_management_fee_native 
    , COALESCE(fees.platform_management_fee_native, 0) as platform_management_fee_native 
    , COALESCE(fees.delegate_service_fee_native, 0) as delegate_service_fee_native
    , COALESCE(fees.platform_service_fee_native, 0) as platform_service_fee_native 
    , COALESCE(fees.fees_native, 0) as fees_native
    , COALESCE(fees.delegate_management_fee_native, 0) + COALESCE(fees.delegate_service_fee_native, 0) AS other_fee_allocation_native
    , COALESCE(fees.platform_management_fee_native, 0) + COALESCE(fees.platform_service_fee_native, 0) AS treasury_fee_allocation_native
    , COALESCE(fees.interest_fee_native, 0) AS lp_fee_allocation_native
    
    -- USD
    , COALESCE(fees.interest_fee, 0) as interest_fee
    , COALESCE(fees.delegate_management_fee, 0) as delegate_management_fee 
    , COALESCE(fees.platform_management_fee, 0) as platform_management_fee 
    , COALESCE(fees.delegate_service_fee, 0) as delegate_service_fee
    , COALESCE(fees.platform_service_fee, 0) as platform_service_fee 
    , COALESCE(fees.fees, 0) as fees
    , COALESCE(fees.delegate_management_fee, 0) + COALESCE(fees.delegate_service_fee, 0) AS other_fee_allocation
    , COALESCE(fees.platform_management_fee, 0) + COALESCE(fees.platform_service_fee, 0) AS treasury_fee_allocation
    , COALESCE(fees.interest_fee, 0) AS lp_fee_allocation

    -- Financial Statement Metrics
    -- Native
    , COALESCE(revenues.revenue_native, 0) as revenue_native
    , COALESCE(token_incentives.token_incentives_native, 0) as token_incentives_native
    , COALESCE(token_incentives.token_incentives_native, 0) as expenses_native
    , COALESCE(revenues.revenue_native, 0) - COALESCE(token_incentives.token_incentives_native, 0) as earnings_native

    -- USD
    , COALESCE(revenues.revenue, 0) as revenue
    , COALESCE(token_incentives.token_incentives, 0) as token_incentives
    , COALESCE(token_incentives.token_incentives, 0) as expenses
    , COALESCE(revenues.revenue, 0) - COALESCE(token_incentives.token_incentives, 0) as earnings

    -- Buybacks (protocol-level, only for MAPLE token)
    , maple_buybacks.buybacks_native
    , maple_buybacks.buybacks_native * maple_price.price as buybacks
    
    -- Treasury Metrics
    -- Native
    , COALESCE(treasury.treasury_native, 0) as treasury_native
    , COALESCE(treasury_native.own_token_treasury_native, 0) as own_token_treasury_native
    , COALESCE(net_treasury.net_treasury_native, 0) as net_treasury_native

    -- USD
    , COALESCE(treasury.treasury, 0) as treasury
    , COALESCE(treasury_native.own_token_treasury, 0) as own_token_treasury
    , COALESCE(net_treasury.net_treasury, 0) as net_treasury

    -- TVL Metrics
    , COALESCE(
        LAST_VALUE(tvl.outstanding_supply IGNORE NULLS) OVER (
            PARTITION BY dts.token
            ORDER BY dts.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ), 0
    ) AS outstanding_supply

    , COALESCE(
        LAST_VALUE(tvl.tvl IGNORE NULLS) OVER (
            PARTITION BY dts.token
            ORDER BY dts.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ), 0
    ) AS tvl

    -- Standardized lending column names (mirror outstanding_supply / tvl above
    -- so Maple lines up with Aave/Sky/Spark/etc. Legacy names kept for backwards compat.)
    , COALESCE(
        LAST_VALUE(tvl.outstanding_supply IGNORE NULLS) OVER (
            PARTITION BY dts.token
            ORDER BY dts.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ), 0
    ) AS lending_loans

    , COALESCE(
        LAST_VALUE(tvl.tvl IGNORE NULLS) OVER (
            PARTITION BY dts.token
            ORDER BY dts.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ), 0
    ) AS lending_deposits

    , COALESCE(
        LAST_VALUE(tvl.tvl IGNORE NULLS) OVER (
            PARTITION BY dts.token
            ORDER BY dts.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ), 0
    ) - COALESCE(
        LAST_VALUE(tvl.outstanding_supply IGNORE NULLS) OVER (
            PARTITION BY dts.token
            ORDER BY dts.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ), 0
    ) AS lending_borrowing_capacity

    -- Bespoke Data
    , COALESCE(usage_ratios.utilization_ratio, 0) as utilization_ratio
    , COALESCE(usage_ratios.capital_efficiency, 0) as capital_efficiency
    , COALESCE(usage_ratios.apy_30day, 0) as apy_30day
    , COALESCE(usage_ratios.apy_7day, 0) as apy_7day
    , COALESCE(deposits.mean_deposit, 0) as mean_deposit
    , COALESCE(deposits.mean_withdrawal, 0) as mean_withdrawal
    , COALESCE(deposits.median_deposit, 0) as median_deposit
    , COALESCE(deposits.median_withdrawal, 0) as median_withdrawal
FROM date_token_spine dts
LEFT JOIN fees
    ON dts.date = fees.date
    AND dts.token = fees.token
LEFT JOIN revenues
    ON dts.date = revenues.date
    AND dts.token = revenues.token
LEFT JOIN token_incentives
    ON dts.date = token_incentives.date
    AND dts.token = token_incentives.token
LEFT JOIN treasury
    ON dts.date = treasury.date
    AND dts.token = treasury.token
LEFT JOIN treasury_native
    ON dts.date = treasury_native.date
    AND dts.token = treasury_native.token
LEFT JOIN net_treasury
    ON dts.date = net_treasury.date
    AND dts.token = net_treasury.token
LEFT JOIN tvl
    ON dts.date = tvl.date
    AND dts.token = tvl.token
LEFT JOIN usage_ratios
    ON dts.date = usage_ratios.date
    AND dts.token = usage_ratios.token
LEFT JOIN deposits
    ON dts.date = deposits.date
    AND dts.token = deposits.token
LEFT JOIN maple_buybacks
    ON dts.date = maple_buybacks.date
    AND dts.token = maple_buybacks.token
LEFT JOIN maple_price
    ON dts.date = maple_price.date
WHERE {{ filter_null_metrics(['fees', 'revenues', 'token_incentives', 'treasury', 'treasury_native', 'net_treasury', 'tvl', 'usage_ratios', 'deposits', 'maple_buybacks']) }}