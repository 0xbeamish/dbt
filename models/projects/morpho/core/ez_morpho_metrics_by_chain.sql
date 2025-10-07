{{
    config(
        materialized="table",
        snowflake_warehouse = 'MORPHO',
        database = 'MORPHO',
        schema = 'core',
        tags=["ez_metrics"],
        alias = 'ez_metrics_by_chain'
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

, chains as (
    select distinct chain from morpho_dau_txns_fees
    union
    select distinct chain from morpho_lending_data
    union
    select distinct chain from morpho_token_incentives
)

, date_spine as (
    select ds.date, c.chain
    from {{ ref("dim_date_spine") }} ds
    cross join chains c
    where ds.date < to_date(sysdate())
        and ds.date >= '2022-07-15'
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
    
from date_spine 
left join morpho_token_incentives using (date, chain)
left join morpho_lending_data using (date, chain)
left join morpho_dau_txns_fees using (date, chain)
