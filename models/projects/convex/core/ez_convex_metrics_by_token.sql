{{
    config(
        materialized='table',
        snowflake_warehouse='CONVEX',
        database='CONVEX',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_token'
    )
}}

with 
    fees_and_revenue as (
        select
            date
            , token
            , sum(fees) as fees
            , sum(revenue) as revenue
            , sum(primary_supply_side_fees) as primary_supply_side_fees
        from {{ ref('fact_convex_revenue') }}
        group by 1, 2
    )
    , token_incentives as (
        select
            date
            , symbol as token
            , coalesce(sum(token_incentives_native), 0) as token_incentives_native
            , coalesce(sum(token_incentives), 0) as token_incentives
        from {{ ref('fact_convex_token_incentives') }}
        group by 1, 2
    )
    , tvl as (
        select
            date
            , symbol as token
            , sum(tvl) as tvl
            , sum(tvl_native) as tvl_native
        from {{ ref('fact_convex_combined_tvl') }}
        where symbol is not null
        group by 1, 2
    )
    , treasury_by_token as (
        select
            date
            , token
            , sum(usd_balance) as treasury
            , sum(native_balance) as treasury_native
        from {{ ref('fact_convex_treasury_balance') }}
        group by 1, 2
    )
    , net_treasury as (
        select
            date
            , token
            , sum(usd_balance) as net_treasury
            , sum(native_balance) as net_treasury_native
        from {{ ref('fact_convex_treasury_balance') }}
        where token != 'CVX'
        group by 1, 2
    )
    , treasury_native as (
        select
            date
            , token
            , sum(usd_balance) as own_token_treasury
            , sum(native_balance) as own_token_treasury_native
        from {{ ref('fact_convex_treasury_balance') }}
        where token = 'CVX'
        group by 1, 2
    )  
    , date_token_spine as (
        SELECT
            distinct
            date
            , token
        from {{ ref('dim_date_spine') }}
        CROSS JOIN (
                    SELECT distinct token from treasury_by_token
                    UNION
                    SELECT distinct token from net_treasury
                    UNION
                    SELECT distinct token from treasury_native
                    UNION
                    SELECT distinct token from token_incentives
                    UNION
                    SELECT distinct token from tvl
                    UNION
                    SELECT distinct token from fees_and_revenue
                    )
        where date between '2020-03-01' and to_date(sysdate())
    )

select
    date_token_spine.date
    , 'convex' as artemis_id
    , date_token_spine.token

    -- Standardized Metrics

    -- Usage Data
    , tvl.tvl

    -- Fee Data
    , fees_and_revenue.fees
    , (coalesce(fees_and_revenue.primary_supply_side_fees, 0) + 0.005) * (coalesce(fees_and_revenue.revenue, 0) + coalesce(fees_and_revenue.primary_supply_side_fees, 0)) as lp_fee_allocation
    , (0.145 * coalesce(fees_and_revenue.revenue, 0) + coalesce(fees_and_revenue.primary_supply_side_fees, 0)) as staking_fee_allocation
    , (0.02 * coalesce(fees_and_revenue.revenue, 0) + coalesce(fees_and_revenue.primary_supply_side_fees, 0)) as treasury_fee_allocation

    -- Financial Statements
    , fees_and_revenue.revenue
    , token_incentives.token_incentives
    , token_incentives.token_incentives as expenses
    , coalesce(fees_and_revenue.revenue, 0) - coalesce(token_incentives.token_incentives, 0) as earnings
    
    -- Treasury Data
    , treasury_by_token.treasury as treasury
    , treasury_by_token.treasury_native as treasury_native
    , net_treasury.net_treasury as net_treasury
    , net_treasury.net_treasury_native as net_treasury_native
    , treasury_native.own_token_treasury as own_token_treasury
    , treasury_native.own_token_treasury_native as own_token_treasury_native

from date_token_spine
left join treasury_by_token
    on date_token_spine.date = treasury_by_token.date
    and date_token_spine.token = treasury_by_token.token
left join net_treasury
    on date_token_spine.date = net_treasury.date
    and date_token_spine.token = net_treasury.token
left join treasury_native
    on date_token_spine.date = treasury_native.date
    and date_token_spine.token = treasury_native.token
left join fees_and_revenue
    on date_token_spine.date = fees_and_revenue.date
    and date_token_spine.token = fees_and_revenue.token
left join token_incentives
    on date_token_spine.date = token_incentives.date
    and date_token_spine.token = token_incentives.token
left join tvl
    on date_token_spine.date = tvl.date
    and date_token_spine.token = tvl.token
where {{ filter_null_metrics(['treasury_by_token', 'net_treasury', 'treasury_native', 'fees_and_revenue', 'token_incentives', 'tvl']) }}