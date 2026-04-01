{{
    config( 
        materialized="incremental",
        snowflake_warehouse="THESANDBOX",
        database="thesandbox",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}    

with supply as (
    select
        date
        , outstanding_supply_native
        , circulating_supply_native
    from {{ ref("fact_thesandbox_supply") }}
)
, market_data as (
    {{ get_coingecko_metrics("the-sandbox") }}
)
, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date >= '2019-10-29' -- min date from metrics CTE
      and date < to_date(sysdate())
)
select
    date_spine.date
    , 'the_sandbox' as artemis_id

    -- Standardized Metrics
    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume
    
    -- Supply Data
    , supply.circulating_supply_native
    , supply.outstanding_supply_native

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join supply using (date)
left join market_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())