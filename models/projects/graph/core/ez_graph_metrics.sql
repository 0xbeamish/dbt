{{
    config(
        materialized="incremental",
        snowflake_warehouse="GRAPH",
        database="GRAPH",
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

with date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date between '2021-08-29' and to_date(sysdate())
)
, revenue_metrics as (
    select
        date,
        sum(burns) as revenue
    from {{ ref("fact_graph_revenue_metrics") }}
    group by 1
)
, issued_supply_metrics as (
    select
        date,
        sum(issued_supply) as total_supply_native,
        sum(issued_supply) as issued_supply_native,
        sum(circulating_supply) as circulating_supply_native
    from {{ ref("fact_graph_issued_supply_metrics") }}
    group by 1
)


, market_metrics as ({{ get_coingecko_metrics("the-graph") }})

select
    date_spine.date as date
    , 'graph' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price as price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    , market_metrics.token_volume as token_volume

    -- Cashflow Data
    , coalesce(revenue_metrics.revenue, 0) as passive_revenue
    , coalesce(revenue_metrics.revenue, 0) as revenue

    -- Issued Supply Data
    , issued_supply_metrics.total_supply_native
    , issued_supply_metrics.issued_supply_native as outstanding_supply_native
    , issued_supply_metrics.circulating_supply_native

    -- Turnover Data
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join revenue_metrics using(date)
left join market_metrics using(date)
left join issued_supply_metrics using(date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date <= to_date(sysdate())