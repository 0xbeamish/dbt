{{
    config(
        materialized="table",
        snowflake_warehouse = 'MORPHO',
        database = 'RESULTS',
        schema = 'EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}


with raw_metrics_by_token as (
    SELECT
        date,
        loan_symbol,
        collat_symbol,
        sum(borrow) as borrow,
        sum(supply) as supply,
        sum(supply) + sum(collateral) as deposit,
        sum(collateral) as collateral,
        sum(tvl) as tvl,
        sum(interest_fees) as interest_fees
    from {{ ref('fact_morpho_daily_metrics_by_market') }}
    group by 1, 2, 3
)
, int_metrics_by_token as (
    select
        date
       , loan_symbol as token
        , sum(borrow) as borrow
        , sum(supply) as supply
        , NULL as collateral
        , sum(interest_fees) as interest_fees
    from raw_metrics_by_token
    group by 1, 2

    UNION ALL

    select
        date
       , collat_symbol as token
        , NULL AS borrow
        , NULL AS supply
        , sum(collateral) as collateral
        , NULL as interest_fees
    from raw_metrics_by_token
    group by 1, 2
)
, metrics_by_token as (
    select
        date
       , token
        , sum(borrow) as borrow
        , sum(supply) as supply
        , sum(collateral) as collateral
        , sum(interest_fees) as interest_fees
    from int_metrics_by_token
    group by 1, 2
)

, all_token_incentives as (
    select date, 'morpho' as token, coalesce(amount_native, 0) as amount_native, coalesce(amount_usd, 0) as amount_usd from {{ ref('fact_morpho_base_token_incentives') }}
    union all
    select date, 'morpho' as token, coalesce(amount_native, 0) as amount_native, coalesce(amount_usd, 0) as amount_usd from {{ ref('fact_morpho_ethereum_token_incentives') }}
)

, morpho_token_incentives as (
    select
        date
        , token
        , sum(coalesce(amount_native, 0)) as token_incentives_native
        , sum(coalesce(amount_usd, 0)) as token_incentives
    from all_token_incentives
    group by 1, 2
)
, treasury_data as (
    select
        date
        , symbol as token
        , sum(case when symbol = 'morpho' then balance else 0 end) as own_token_treasury
        , sum(case when symbol = 'morpho' then balance_native else 0 end) as own_token_treasury_native
        , sum(case when symbol <> 'morpho' then balance else 0 end) as net_treasury
        , sum(balance) as treasury
    from {{ ref("fact_morpho_treasury_balances") }}
    group by 1, 2
)

, date_spine as (
    {{ custom_date_spine(ctes_list=['metrics_by_token', 'morpho_token_incentives', 'treasury_data'], column_name='token') }}
)

select
    date_spine.date
    , 'morpho' as artemis_id
    , date_spine.token

    -- Standardized Metrics

    -- Usage Data
    , metrics_by_token.borrow as lending_loans
    , metrics_by_token.supply as lending_loan_capacity
    , coalesce(metrics_by_token.supply, 0) - coalesce(metrics_by_token.borrow, 0) as lending_borrowing_capacity
    , coalesce(metrics_by_token.collateral, 0) + coalesce(metrics_by_token.supply, 0) as lending_deposits
    , metrics_by_token.collateral as lending_collateral
    , coalesce(metrics_by_token.collateral, 0) + coalesce(metrics_by_token.supply, 0) - coalesce(metrics_by_token.borrow, 0) as tvl
    
    -- Fee Metrics
    , metrics_by_token.interest_fees as lending_interest_fees
    , metrics_by_token.interest_fees as fees
    
    -- Financial Statements
    , 0 as revenue
    , morpho_token_incentives.token_incentives_native
    , morpho_token_incentives.token_incentives
    , coalesce(revenue, 0) - coalesce(morpho_token_incentives.token_incentives, 0) as earnings

    -- Treasury Data
    , treasury_data.own_token_treasury
    , treasury_data.own_token_treasury_native
    , treasury_data.net_treasury
    , treasury_data.treasury
    
from date_spine
left join morpho_token_incentives
    on date_spine.date = morpho_token_incentives.date
    and date_spine.token = morpho_token_incentives.token
left join metrics_by_token
    on date_spine.date = metrics_by_token.date
    and date_spine.token = metrics_by_token.token
left join treasury_data
    on date_spine.date = treasury_data.date
    and date_spine.token = treasury_data.token
where {{ filter_null_metrics(['morpho_token_incentives', 'metrics_by_token', 'treasury_data']) }}
