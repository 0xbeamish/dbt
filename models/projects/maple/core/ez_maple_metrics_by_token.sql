
{{ 
    config(
        materialized='table',
        snowflake_warehouse='MAPLE',
        database='MAPLE',
        schema='core',
        tags=["ez_metrics"],
        alias='ez_metrics_by_token'
    )
}}

with fees as (
    SELECT
        date,
        asset as token,
        SUM(net_interest_native) AS fees_native,
        SUM(net_interest_usd) AS fees,
        SUM(platform_fees_native) AS platform_fees_native,
        SUM(platform_fees_usd) AS platform_fees,
        SUM(delegate_fees_native) AS delegate_fees_native,
        SUM(delegate_fees_usd) AS delegate_fees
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
, treasury as (
    SELECT
        date,
        token,
        SUM(native_balance) AS treasury_value_native,
        SUM(usd_balance) AS treasury_value
    FROM {{ ref('fact_maple_treasury') }}
    GROUP BY 1, 2
)
, treasury_native as (
    SELECT
        date,
        token,
        SUM(native_balance) AS own_token_treasury_native,
        SUM(usd_balance) AS own_token_treasury
    FROM {{ ref('fact_maple_treasury') }}
    WHERE token = 'MPL'
    GROUP BY 1, 2
)
, net_treasury as (
    SELECT
        date,
        token,
        SUM(native_balance) AS net_treasury_value_native,
        SUM(usd_balance) AS net_treasury_value
    FROM {{ ref('fact_maple_treasury') }}
    WHERE token <> 'MPL'
    GROUP BY 1, 2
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
                )
    where date between '2020-03-01' and to_date(sysdate())
)

SELECT
    dts.date
    , UPPER(dts.token) as token

    -- Standardized Metrics
    -- Native
    , fees.fees_native as interest_fees_native
    , fees.platform_fees_native as platform_fees_native
    , fees.delegate_fees_native as delegate_fees_native
    , fees.fees_native as fees_native
    , fees.fees_native - fees.platform_fees_native - fees.delegate_fees_native as lp_fee_allocation_native
    , fees.platform_fees_native + fees.delegate_fees_native as other_fee_allocation_native
    
    -- USD
    , fees.fees as interest_fees
    , fees.platform_fees as platform_fees
    , fees.delegate_fees as delegate_fees
    , fees.fees as fees
    , fees.fees - fees.platform_fees - fees.delegate_fees as lp_fee_allocation
    , fees.platform_fees + fees.delegate_fees as other_fee_allocation

    -- Financial Statement Metrics
    -- Native
    , revenues.revenue_native
    , token_incentives.token_incentives_native
    , token_incentives.token_incentives_native as expenses_native
    , revenues.revenue_native - token_incentives.token_incentives_native as earnings_native
    
    -- USD
    , revenues.revenue
    , token_incentives.token_incentives
    , token_incentives.token_incentives as expenses
    ,revenues.revenue - token_incentives.token_incentives as earnings
    
    -- Treasury Metrics
    -- Native
    , treasury.treasury_value as treasury_native
    , treasury_native.own_token_treasury_native as own_token_treasury_native
    , net_treasury.net_treasury_value as net_treasury_native

    -- USD
    , treasury.treasury_value as treasury
    , treasury_native.own_token_treasury as own_token_treasury
    , net_treasury.net_treasury_value as net_treasury
FROM
    date_token_spine dts
full join fees using(date, token)
full join revenues using(date, token)
full join token_incentives using(date, token)
full join treasury using(date, token)
full join treasury_native using(date, token)
full join net_treasury using(date, token)
WHERE dts.date < to_date(sysdate())