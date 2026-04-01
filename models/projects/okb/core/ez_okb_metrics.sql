{{
    config(
        materialized="incremental",
        snowflake_warehouse="OKB",
        database="okb",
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
    select date from {{ ref("dim_date_spine") }}
    WHERE date between '2018-06-06' and to_date(sysdate())
)
, buyback_data as (
    select
        date,
        buyback_native,
        buyback
    from {{ ref("fact_okb_buybacks") }}
)
, supply_data as (
    select 
        date
        , max_supply_native
        , total_supply_native
        , issued_supply_native
        , circulating_supply_native
    from {{ ref("fact_okb_supply") }}
)
, market_data as ({{ get_coingecko_metrics("okb") }})

select
    ds.date

    -- Standardized Metrics

    -- Price Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Financial Statements

    , buyback_data.buyback as buybacks
    -- Supply Data

    , supply_data.max_supply_native
    , supply_data.total_supply_native
    , supply_data.issued_supply_native as outstanding_supply_native
    , supply_data.circulating_supply_native

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join buyback_data using(date)
left join supply_data using(date)
left join market_data using(date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())
