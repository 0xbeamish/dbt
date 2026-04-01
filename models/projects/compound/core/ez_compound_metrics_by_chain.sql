{{
    config(
        materialized="table",
        snowflake_warehouse="COMPOUND",
        database="compound",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    compound_by_chain as (
        SELECT
            date,
            chain,
            sum(daily_borrows_usd) as daily_borrows_usd,
            sum(daily_supply_usd) as daily_supply_usd,
            sum(tvl) as tvl,
            sum(interest_rate_fees) as interest_rate_fees,
            sum(reserve_factor_fees) as reserve_factor_fees,
            max(borrow_apr) as borrow_apr
        from {{ ref("fact_compound_lending_by_date_token_chain") }}
        group by 1, 2
    ),
    token_incentives as (
        select
            day as date,
            'ethereum' as chain,
            sum(total_usd_value) as token_incentives
        from {{ ref('fact_compound_token_incentives') }}
        group by 1, 2
    )
    , price_data as ({{ get_coingecko_metrics("compound-governance-token") }})
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                "compound_by_chain",
                "token_incentives"
            ],
            column_name='chain'
        ) }}
    )

select
    date_spine.date
    , 'compound' as artemis_id
    , date_spine.chain

    -- Standardized metrics
    -- Market Metrics
    , price_data.price
    , price_data.market_cap
    , price_data.fdmc
    , price_data.token_volume

    -- Usage Metrics
    , compound_by_chain.daily_borrows_usd as lending_loans
    , compound_by_chain.daily_supply_usd as lending_deposits
    , compound_by_chain.tvl

    -- Financial Metrics
    , compound_by_chain.interest_rate_fees as lending_interest_fees
    , compound_by_chain.interest_rate_fees as fees
    , compound_by_chain.reserve_factor_fees as revenue
    , coalesce(token_incentives.token_incentives, 0) as token_incentives
    , coalesce(compound_by_chain.reserve_factor_fees, 0) - coalesce(token_incentives.token_incentives, 0) as earnings

    -- Other Metrics
    , price_data.token_turnover_circulating
    , price_data.token_turnover_fdv

from date_spine
left join compound_by_chain using (date, chain)
left join token_incentives using (date, chain)
left join price_data using (date)
