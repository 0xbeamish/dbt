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

with metrics_by_token as (
    SELECT
        date,
        loan_symbol,
        collat_symbol,
        sum(borrow) as borrow,
        sum(supply) as supply,
        sum(supply) + sum(collateral) as deposit,
        sum(collateral) as collateral,
        sum(tvl) as tvl
    from {{ ref('fact_morpho_daily_metrics_by_market') }}
    group by 1, 2, 3
)
, metrics_by_token_group as (
    select
        date
       , case
            when loan_symbol ilike '%ETH%' then 'ETH'
            when loan_symbol ilike '%BTC%' then 'BTC'
            when loan_symbol in ('USDT', 'USDC', 'USDE') then loan_symbol
            when loan_symbol ilike '%usd%' or loan_symbol in ('frax', 'dai', 'sdai', 'usr') or loan_symbol ilike '%eur%' then 'Stablecoin'
            when loan_symbol in (
                'DOGE','FARTCOIN','PEPE','SHIB','BONK','CHILLGUY','WIF','FLOKI','DOGS','PURR',
                'TRUMP','MELANIA','PENGU','GOAT','VINE','BOME','HMSTR','GRIFFAIN','ANIME','BERA',
                'POPCAT','MEME','MEW','TURBO'
            ) then 'Memecoins'
            else 'Others'
        end as token_type
        , sum(borrow) as borrow
        , sum(supply) as supply
        , NULL as collateral
    from metrics_by_token
    group by 1, 2

    UNION ALL

    select
        date
       , case
            when collat_symbol ilike '%PT%' then 'PT (Pendle)'
            when collat_symbol ilike '%ETH%' then 'ETH'
            when collat_symbol ilike '%CBBTC%' then collat_symbol
            when collat_symbol ilike '%BTC%' then 'Other BTC'
            when collat_symbol ilike '%usd%' or collat_symbol in ('frax', 'dai', 'sdai', 'usr') or collat_symbol ilike '%eur%' then 'Stablecoin'
            else 'Others'
        end as token_type
        , NULL AS borrow
        , NULL AS supply
        , sum(collateral) as collateral
    from metrics_by_token
    group by 1, 2
)
, combined_data as (
    select
        date
        , token_type
        , borrow as lending_loans
        , supply as lending_loan_capacity
        , coalesce(supply, 0) - coalesce(borrow, 0) as lending_borrowing_capacity
        , collateral as lending_collateral
    from metrics_by_token_group
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['combined_data'], column_name='token_type') }}
)

select
    date_spine.date
    , date_spine.token_type
    , combined_data.lending_loans
    , combined_data.lending_loan_capacity
    , combined_data.lending_borrowing_capacity
    , combined_data.lending_collateral
from date_spine
left join combined_data using (date, token_type)
