{{
    config(
        materialized="table",
        snowflake_warehouse="venus",
        database="venus",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    venus_by_chain as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_venus_v4_lending_bsc"),
                ],
            )
        }}
    )
    , venus_by_chain_metrics as (
        select
            date
            , chain
            , sum(daily_borrows_usd) as daily_borrows_usd
            , sum(daily_supply_usd) as daily_supply_usd
            , sum(tvl) as tvl
            , sum(interest_rate_fees) as lending_interest_fees
            , sum(reserve_factor_fees) as revenue
        from venus_by_chain
        group by 1, 2
    )
    , token_incentives as (
        select
            date,
            'bsc' as chain,
            token_incentives as token_incentives
        from {{ref('fact_venus_token_incentives')}}
    )
    , custom_date_spine as (
        {{ custom_date_spine(ctes_list=["venus_by_chain_metrics", "token_incentives"], column_name="chain") }}
    )
select
    custom_date_spine.date
    , 'venus' as artemis_id
    , custom_date_spine.chain
    
    -- Standardized metrics

    -- Usage metrics
    , venus_by_chain_metrics.daily_borrows_usd as lending_loans
    , venus_by_chain_metrics.daily_supply_usd as lending_deposits
    , venus_by_chain_metrics.tvl as tvl

    -- Financial metrics
    , venus_by_chain_metrics.lending_interest_fees
    , venus_by_chain_metrics.revenue
    , coalesce(token_incentives.token_incentives, 0) as token_incentives
    , coalesce(venus_by_chain_metrics.revenue, 0) - coalesce(token_incentives.token_incentives, 0) as earnings
from custom_date_spine
left join token_incentives using (date, chain)
left join venus_by_chain_metrics using (date, chain)
where custom_date_spine.date < to_date(sysdate())