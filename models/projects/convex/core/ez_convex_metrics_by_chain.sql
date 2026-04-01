{{
    config(
        materialized='table',
        snowflake_warehouse='CONVEX',
        database='CONVEX',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_chain'
    )
}}

with
 fees_and_revenue as (
    select
        date
        , chain
        , sum(fees) as fees
        , sum(revenue) as revenue
        , sum(primary_supply_side_fees) as primary_supply_side_fees
    from {{ ref('fact_convex_revenue') }}
    group by 1, 2
 )
, token_incentives as (
    select
        date
        , 'ethereum' as chain
        , coalesce(sum(token_incentives), 0) as token_incentives
    from {{ ref('fact_convex_token_incentives') }}
    group by 1, 2
)
, tvl as (
    select
        date
        , 'ethereum' as chain
        , sum(tvl) as tvl
    from {{ ref('fact_convex_combined_tvl') }}
    group by 1, 2
)
, treasury as (
    select
        date
        , chain
        , sum(usd_balance) as treasury
        , sum(native_balance) as treasury_native
    from {{ ref('fact_convex_treasury_balance') }}
    group by 1, 2
)
, net_treasury as (
    select
        date
        , chain
        , sum(usd_balance) as net_treasury
        , sum(native_balance) as net_treasury_native
    from {{ ref('fact_convex_treasury_balance') }}
    where token != 'CVX'
    group by 1, 2
)
, treasury_native as (
    select
        date
        , chain
        , sum(usd_balance) as own_token_treasury
        , sum(native_balance) as own_token_treasury_native
    from {{ ref('fact_convex_treasury_balance') }}
    where token = 'CVX'
    group by 1, 2
)  
, date_chain_spine as (
    SELECT
        distinct
        date,
        chain
    FROM {{ ref('dim_date_spine') }}
    CROSS JOIN (SELECT distinct chain from fees_and_revenue
                UNION
                SELECT distinct chain from treasury
                UNION
                SELECT distinct chain from net_treasury
                UNION
                SELECT distinct chain from treasury_native
                )
    where date between '2020-03-01' and to_date(sysdate())
)

select
    date_chain_spine.date
    , 'convex' as artemis_id
    , date_chain_spine.chain

    -- Standardized Metrics

    -- Usage Data
    , tvl.tvl
    , tvl.tvl as net_deposits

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
    , treasury.treasury as treasury
    , treasury.treasury_native as treasury_native
    , net_treasury.net_treasury as net_treasury
    , net_treasury.net_treasury_native as net_treasury_native
    , treasury_native.own_token_treasury as own_token_treasury
    , treasury_native.own_token_treasury_native as own_token_treasury_native

from date_chain_spine
left join fees_and_revenue using (date, chain)
left join tvl using (date, chain)
left join treasury using (date, chain)
left join net_treasury using (date, chain)
left join treasury_native using (date, chain)
left join token_incentives using (date, chain)