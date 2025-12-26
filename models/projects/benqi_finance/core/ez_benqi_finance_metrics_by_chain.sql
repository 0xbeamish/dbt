{{
    config(
        materialized="table",
        snowflake_warehouse="BENQI_FINANCE",
        database="benqi_finance",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

with
    benqi_by_market as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_benqi_avalanche_borrows_deposits"),
                ],
            )
        }}
    )
    , benqi_by_chain as (
        select
            date
            , chain
            , sum(daily_borrows_usd) as daily_borrows_usd
            , sum(daily_supply_usd) as daily_supply_usd
            , sum(tvl) as tvl
            , sum(interest_rate_fees) as interest_rate_fees
            , sum(reserve_factor_fees) as reserve_factor_fees
        from benqi_by_market
        group by 1, 2
    )

select
    benqi_by_chain.date
    , 'benqi_finance' as artemis_id
    , benqi_by_chain.chain

    -- Standardized Metrics
    -- Usage Data
    , benqi_by_chain.daily_borrows_usd as lending_loans
    , benqi_by_chain.daily_supply_usd as lending_deposits
    , benqi_by_chain.tvl

    -- Fee Metrics
    , benqi_by_chain.interest_rate_fees as lending_interest_fees
    , benqi_by_chain.interest_rate_fees as fees

    -- Financial Metrics
    , benqi_by_chain.reserve_factor_fees as revenue
from benqi_by_chain
where benqi_by_chain.date < to_date(sysdate())