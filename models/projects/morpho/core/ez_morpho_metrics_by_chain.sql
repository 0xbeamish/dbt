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

with morpho_lending_data as (
    select
        date
        , chain
        , sum(borrow) as borrow
        , sum(supply) as supply
        , sum(supply) + sum(collateral) as deposit
        , sum(collateral) as collateral
        , sum(tvl) as tvl
        , sum(interest_fees) as interest_fees
    from {{ ref("fact_morpho_daily_metrics_by_market") }}
    group by 1, 2
)

, morpho_dau_txns_fees as (
    SELECT
        block_timestamp::date as date,
        chain,
        count(distinct usr) as dau,
        count(*) as txns
    FROM {{ ref("fact_morpho_events_agg") }}
    WHERE collateral_token <> '0xda1c2c3c8fad503662e41e324fc644dc2c5e0ccd'
    GROUP BY 1, 2
)

, all_token_incentives as (
    select date, chain, coalesce(amount_native, 0) as amount_native, coalesce(amount_usd, 0) as amount_usd from {{ ref('fact_morpho_base_token_incentives') }}
    union all
    select date, chain, coalesce(amount_native, 0) as amount_native, coalesce(amount_usd, 0) as amount_usd from {{ ref('fact_morpho_ethereum_token_incentives') }}
)

, morpho_token_incentives as (
    select
        date
        , chain
        , sum(coalesce(amount_native, 0)) as token_incentives_native
        , sum(coalesce(amount_usd, 0)) as token_incentives
    from all_token_incentives
    group by 1, 2
)
, treasury_data as (
    select
        date
        , chain
        , sum(case when symbol = 'morpho' then balance else 0 end) as own_token_treasury
        , sum(case when symbol = 'morpho' then balance_native else 0 end) as own_token_treasury_native
        , sum(case when symbol <> 'morpho' then balance else 0 end) as net_treasury
        , sum(balance) as treasury
    from {{ ref("fact_morpho_treasury_balances") }}
    group by 1, 2
)

, date_spine as (
    {{ custom_date_spine(ctes_list=['morpho_dau_txns_fees', 'morpho_lending_data', 'morpho_token_incentives', 'treasury_data'], column_name='chain') }}
)

select
    date_spine.date
    , 'morpho' as artemis_id
    , date_spine.chain

    -- Standardized Metrics

    -- Usage Data
    , morpho_dau_txns_fees.dau as lending_dau
    , morpho_dau_txns_fees.txns as lending_txns
    , morpho_lending_data.borrow as lending_loans
    , morpho_lending_data.supply as lending_loan_capacity
    , coalesce(morpho_lending_data.supply, 0) - coalesce(morpho_lending_data.borrow, 0) as lending_borrowing_capacity
    , morpho_lending_data.deposit as lending_deposits
    , morpho_lending_data.collateral as lending_collateral
    , morpho_lending_data.tvl
    
    -- Fee Metrics
    , morpho_lending_data.interest_fees as lending_interest_fees
    , morpho_lending_data.interest_fees as fees
    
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
left join morpho_token_incentives using (date, chain)
left join morpho_lending_data using (date, chain)
left join morpho_dau_txns_fees using (date, chain)
left join treasury_data using (date, chain)
