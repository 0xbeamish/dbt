{{
    config(
        materialized="incremental",
        snowflake_warehouse="ENS",
        database="ENS",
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
    where date between '2023-05-01' and to_date(sysdate())
)
, revenue_metrics as (
    select
        date,
        sum(revenue) as revenue
    from {{ ref("fact_ens_revenue") }}
    group by date
)
, issued_supply_metrics as (
    select
        date,
        max_supply as max_supply_native,
        total_supply as total_supply_native,
        outstanding_supply as outstanding_supply_native,
        circulating_supply_native
    from {{ ref("fact_ens_issued_supply_metrics") }}

)
, market_metrics as (
    {{get_coingecko_metrics("ethereum-name-service")}}
)
select 
    ds.date,
    'ens' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price as price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    , market_metrics.token_volume as token_volume

    -- Financial Statement Data
    , revenue_metrics.revenue as passive_revenue
    , revenue_metrics.revenue

    -- Issued Supply Data
    , issued_supply_metrics.max_supply_native
    , issued_supply_metrics.total_supply_native
    , issued_supply_metrics.outstanding_supply_native
    , issued_supply_metrics.circulating_supply_native

    -- Token Turnover Data
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join revenue_metrics using (date)
left join issued_supply_metrics using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())