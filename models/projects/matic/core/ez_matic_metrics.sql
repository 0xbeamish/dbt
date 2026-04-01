{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYGON",
        database="matic",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{%  set backfill_date = var("backfill_date", None) %}

with supply_data as (
    select 
        date
        , outstanding_supply_native_matic
        , circulating_supply_native_matic
        , total_supply_native_matic
        , gross_emissions_native
        , premine_unlocks_native
    from {{ ref("fact_polygon_supply") }}
)
, price_data as (
    {{ get_coingecko_metrics("matic-network") }} -- This is purposefully set to track the old, deprecated MATIC token
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'supply_data',
            'price_data'
        ]
    ) }}
)
select
    date_spine.date

    -- Market Data  
    , price_data.price
    , price_data.market_cap -- We pull this via the coingecko API, for some reason market cap becomes available again in October 2025 even though the token was deprecated so that data looks a bit weird
    , price_data.fdmc
    , price_data.token_volume

    -- Supply Data
    , supply_data.outstanding_supply_native_matic as outstanding_supply_native
    , supply_data.circulating_supply_native_matic as circulating_supply_native
    , supply_data.total_supply_native_matic as total_supply_native
    , supply_data.gross_emissions_native
    , supply_data.premine_unlocks_native

    -- Timestamps
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join price_data using (date)
left join supply_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date <= to_date(sysdate())