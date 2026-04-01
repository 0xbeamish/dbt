{{
    config(
        materialized="table",
        snowflake_warehouse="NADO",
        database="nado",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with
    -- Get balances by token
    balances_by_token as (
        select
            date,
            address,
            contract_address,
            balance
        from {{ ref('fact_nado_clearinghouse_balances_by_token') }}
    )

    -- Get prices for ink chain tokens
    , ink_prices as (
        {{ get_multiple_coingecko_price_with_latest('ink') }}
    )

    -- Join with prices to calculate USD value
    , balances_with_prices as (
        select
            b.date,
            b.address,
            b.contract_address,
            b.balance,
            p.price,
            b.balance * coalesce(p.price, 0) as balance_usd
        from balances_by_token b
        left join ink_prices p
            on b.contract_address = p.contract_address
            and b.date = p.date
    )

    -- Aggregate to daily TVL
    , daily_tvl as (
        select
            date,
            sum(balance_usd) as tvl
        from balances_with_prices
        group by date
    )

    , date_spine AS (
        {{
            custom_date_spine(
                ctes_list=[
                    'daily_tvl'
                ]
            )
        }}
    )

select
    ds.date,
    'ink' as chain,
    coalesce(dt.tvl, 0) as tvl
from date_spine ds
left join daily_tvl dt
    on ds.date = dt.date
