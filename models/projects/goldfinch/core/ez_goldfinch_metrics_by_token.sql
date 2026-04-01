{{
    config(
        materialized="table"
        , snowflake_warehouse="GOLDFINCH"
        , database="goldfinch"
        , schema="core"
        , alias="ez_metrics_by_token"
        , group="ez_metrics",
 tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}  

with fees_tvl_metrics as(
    SELECT
        date,
        'USDC' as token,
        SUM(interest_fees) as interest_fees,
        SUM(supply_side_fees) as supply_side_fees, 
        SUM(interest_revenue) as interest_revenue,
        SUM(withdrawal_revenue) as withdrawal_revenue,
        AVG(net_deposits) as net_deposits,
        AVG(tvl) as tvl
    FROM {{ ref('fact_goldfinch_metrics') }}
    GROUP BY date
)
, token_incentives_cte as (
    SELECT
        date,
        token,
        SUM(amount_usd) as token_incentives
    FROM {{ ref('fact_goldfinch_token_incentives') }}
    GROUP BY date, token
)
, treasury_by_token as (
    select
        date,
        token,
        sum(usd_balance) as treasury
    from {{ ref('fact_goldfinch_treasury') }}
    group by 1, 2
)
, net_treasury as (
    select
        date,
        token,
        sum(usd_balance) as net_treasury
    from {{ ref('fact_goldfinch_treasury') }}
    where token != 'GFI'
    group by 1, 2
)
, treasury_native as (
    select
        date,
        token,
        sum(usd_balance) as own_token_treasury
    from {{ ref('fact_goldfinch_treasury') }}
    where token = 'GFI'
    group by 1, 2
)  
, token_holder_data as (
    select
        date
        , 'GFI' as token
        , token_holder_count
    from {{ ref("fact_goldfinch_tokenholders")}}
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
                SELECT distinct token from token_incentives_cte
                UNION
                SELECT distinct token from fees_tvl_metrics
                )
    where date between '2020-03-01' and to_date(sysdate())
)

SELECT
    dts.date
    , dts.token    

    -- Standardized Metrics

    -- Lending Metrics
    , coalesce(m.net_deposits,0) as lending_deposits
    , coalesce(m.tvl,0) as lending_loan_capacity
    , coalesce(m.tvl,0) as tvl

    -- Fee Data
    , coalesce(m.interest_revenue,0) as lending_interest_fees
    , coalesce(m.interest_fees,0) + coalesce(m.withdrawal_revenue,0) as fees
    , coalesce(m.supply_side_fees,0) as lp_fee_allocation
    , coalesce(m.interest_revenue,0) + coalesce(m.withdrawal_revenue,0) as treasury_fee_allocation
        -- This is cashflow to the DAO-controlled treasury

    -- Financial Statements
    , coalesce(m.interest_revenue,0) + coalesce(m.withdrawal_revenue,0) as passive_revenue
    , coalesce(m.interest_revenue,0) + coalesce(m.withdrawal_revenue,0) as revenue
    , coalesce(ti.token_incentives,0) as token_incentives
    , 0 as operating_expenses
    , token_incentives + operating_expenses as total_expenses
    , revenue - total_expenses as earnings
    
    -- Treasury Metrics
    , coalesce(treasury_by_token.treasury, 0) as treasury
    , coalesce(net_treasury.net_treasury, 0) as net_treasury
    , coalesce(treasury_native.own_token_treasury, 0) as own_token_treasury
    
    , token_holder_count
FROM date_token_spine dts
FULL JOIN fees_tvl_metrics m
    ON dts.date = m.date
    AND dts.token = m.token
FULL JOIN token_incentives_cte ti
    ON dts.date = ti.date
    AND dts.token = ti.token
FULL JOIN treasury_by_token
    ON dts.date = treasury_by_token.date
    AND dts.token = treasury_by_token.token
FULL JOIN net_treasury
    ON dts.date = net_treasury.date
    AND dts.token = net_treasury.token
FULL JOIN treasury_native
    ON dts.date = treasury_native.date
    AND dts.token = treasury_native.token
FULL JOIN token_holder_data th
    ON dts.date = th.date
    AND dts.token = th.token
WHERE dts.date < to_date(sysdate())
    AND {{ filter_null_metrics(['m', 'ti', 'treasury_by_token', 'net_treasury', 'treasury_native', 'th']) }}