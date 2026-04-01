{{
    config(
        materialized="incremental",
        snowflake_warehouse="BENQI_FINANCE",
        database="benqi_finance",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    benqi_by_chain as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_benqi_avalanche_borrows_deposits"),
                ],
            )
        }}
    )
    , benqi_metrics as (
        select
            date
            , coalesce(sum(daily_borrows_usd), 0) as daily_borrows_usd
            , coalesce(sum(daily_supply_usd), 0) as daily_supply_usd
            , coalesce(sum(tvl), 0) as tvl
            , coalesce(sum(interest_rate_fees), 0) as interest_rate_fees
            , coalesce(sum(reserve_factor_fees), 0) as revenue
        from benqi_by_chain
        group by 1
    )
    , market_metrics as ({{ get_coingecko_metrics("benqi") }})
    , date_spine as (
        {{ custom_date_spine(ctes_list=["benqi_metrics", "market_metrics"])}}
    )

select
    ds.date
    , 'benqi_finance' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , benqi_metrics.daily_borrows_usd as lending_loans
    , benqi_metrics.daily_supply_usd as lending_deposits
    , benqi_metrics.tvl
    
    -- Fee metrics
    , benqi_metrics.interest_rate_fees as lending_interest_fees
    , benqi_metrics.interest_rate_fees as fees
    
    -- Financial Metrics
    , benqi_metrics.revenue

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_fdv
    , market_metrics.token_turnover_circulating

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from 
    date_spine ds
left join benqi_metrics using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())