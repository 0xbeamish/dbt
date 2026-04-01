{{
    config(
        materialized='table',
        snowflake_warehouse='BALANCER',
        database='BALANCER',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_token'
    )
}}

with swap_metrics as (
    SELECT
        block_timestamp::date as date,
        token_in_symbol as token,
        count(*) as number_of_swaps,
        count(distinct sender) as unique_traders,
        sum(trading_volume) as trading_volume,
        sum(trading_volume_native) as trading_volume_native,
        sum(fee_usd) as trading_fees,
        sum(fee_native) as trading_fees_native,
        sum(service_cash_flow) as primary_supply_side_revenue,
        sum(service_cash_flow_native) as primary_supply_side_revenue_native,
        sum(treasury_cash_flow + vebal_cash_flow) as revenue,
        sum(treasury_cash_flow_native + vebal_cash_flow_native) as revenue_native,

        sum(service_cash_flow) as service_fee_allocation,
        sum(service_cash_flow_native) as service_fee_allocation_native,
        sum(treasury_cash_flow) as treasury_fee_allocation,
        sum(treasury_cash_flow_native) as treasury_fee_allocation_native,
        sum(vebal_cash_flow) as staking_fee_allocation,
        sum(vebal_cash_flow_native) as staking_fee_allocation_native,

    FROM {{ ref('ez_balancer_dex_swaps') }}
    group by 1,2
)
, tvl as (
    SELECT
        date,
        token,
        sum(token_balance) as tvl_native,
        sum(amount_usd) as tvl_usd
    FROM {{ ref('fact_balancer_tvl_by_chain_and_token') }}
    where amount_usd > 0
    group by 1,2
)
, treasury_by_token as (
    SELECT
        date,
        token,
        sum(usd_balance) as treasury_value,
        sum(native_balance) as treasury_value_native
    FROM {{ ref('fact_balancer_treasury_by_token') }}
    where usd_balance > 0
    group by 1,2
)
, net_treasury as (
    SELECT
        date,
        token,
        sum(usd_balance) as net_treasury_usd,
        sum(native_balance) as net_treasury_native
    FROM {{ ref('fact_balancer_treasury_by_token') }}
    where token <> 'BAL'
    and usd_balance > 0
    group by 1,2
)
, treasury_native as (
    SELECT
        date,
        token,
        sum(native_balance) as treasury_native,
        sum(usd_balance) as own_token_treasury
    FROM {{ ref('fact_balancer_treasury_by_token') }}
    where token = 'BAL'
    and native_balance > 0
    group by 1,2
)
, token_incentives as (
    SELECT
        date,
        token,
        sum(amount_usd) as token_incentives,
        sum(amount_native) as token_incentives_native
    FROM {{ ref('fact_balancer_token_incentives') }}
    group by 1,2
)
, date_token_spine as (
    SELECT
        distinct
        date,
        token
    from {{ ref('dim_date_spine') }}
    CROSS JOIN (
                SELECT distinct token from treasury_by_token
                UNION
                SELECT distinct token from net_treasury
                UNION
                SELECT distinct token from treasury_native
                UNION
                SELECT distinct token from tvl
                )
    where date between '2020-03-01' and to_date(sysdate()) and token is not null
)
select
    date_token_spine.date
    , 'balancer' as artemis_id
    , upper(date_token_spine.token) as token

    --Usage Data
    , swap_metrics.unique_traders as spot_dau
    , swap_metrics.unique_traders as dau
    , swap_metrics.number_of_swaps as spot_txns
    , swap_metrics.number_of_swaps as txns
    , tvl.tvl_usd as tvl
    , swap_metrics.trading_volume as spot_volume

    --Fee Data
    , swap_metrics.trading_fees_native as fees_native
    , swap_metrics.trading_fees as spot_fees
    , swap_metrics.trading_fees as fees

    --Fee Allocation
    , swap_metrics.service_fee_allocation as lp_fee_allocation
    , swap_metrics.treasury_fee_allocation as foundation_fee_allocation
    , swap_metrics.staking_fee_allocation as staking_fee_allocation

    --Financial Statements
    , swap_metrics.revenue_native as revenue_native
    , swap_metrics.revenue as revenue
    , coalesce(token_incentives.token_incentives, 0) as token_incentives
    , coalesce(swap_metrics.revenue, 0) - coalesce(token_incentives.token_incentives, 0) as earnings

    -- Treasury Metrics
    , treasury_by_token.treasury_value as treasury
    , treasury_native.own_token_treasury as own_token_treasury
    , net_treasury.net_treasury_usd as net_treasury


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
left join swap_metrics
    on date_token_spine.date = swap_metrics.date
    and date_token_spine.token = swap_metrics.token
left join tvl
    on date_token_spine.date = tvl.date
    and date_token_spine.token = tvl.token
left join token_incentives
    on date_token_spine.date = token_incentives.date
    and date_token_spine.token = token_incentives.token
where {{ filter_null_metrics(['treasury_by_token', 'net_treasury', 'treasury_native', 'swap_metrics', 'tvl', 'token_incentives']) }}