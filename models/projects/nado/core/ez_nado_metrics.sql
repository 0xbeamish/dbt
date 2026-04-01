{{
    config(
        materialized="incremental",
        snowflake_warehouse="NADO",
        database="nado",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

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
    coalesce(dt.tvl, 0) as tvl,
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine ds
left join daily_tvl dt
    on ds.date = dt.date
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())
