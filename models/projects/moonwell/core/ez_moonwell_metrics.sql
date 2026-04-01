{{
    config(
        materialized="incremental",
        snowflake_warehouse="MOONWELL",
        database="moonwell",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    moonwell_by_chain as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_moonwell_base_borrows_deposits"),
                ],
            )
        }}
    )
    , moonwell_metrics as (
        select
            date
            , sum(daily_borrows_usd) as daily_borrows_usd
            , sum(daily_supply_usd) as daily_supply_usd
            , sum(tvl) as tvl
            , sum(interest_rate_fees) as interest_rate_fees
            , sum(reserve_factor_fees) as revenue
        from moonwell_by_chain
        group by 1
    )
    , market_data as ({{ get_coingecko_metrics("moonwell-artemis") }})
    , date_spine as (
        {{ custom_date_spine(ctes_list=["moonwell_metrics", "market_data"]) }}
    )

select
    ds.date
    , 'moonwell' as artemis_id

    -- Standardized Metrics
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Metrics
    , moonwell_metrics.daily_borrows_usd as lending_loans
    , moonwell_metrics.daily_supply_usd as lending_deposits
    , moonwell_metrics.tvl

    -- Financial Metrics
    , moonwell_metrics.interest_rate_fees as lending_interest_fees
    , moonwell_metrics.interest_rate_fees as fees
    , moonwell_metrics.revenue

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join moonwell_metrics using (date)
left join market_data using (date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())