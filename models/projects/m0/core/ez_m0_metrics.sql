{{
    config(
        materialized="incremental",
        snowflake_warehouse="M0",
        database="m0",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with owned_supply as (
    select date, amount as circulating_supply_native
    from {{ ref("fact_m0_owned_supply") }}
)
, collateral_supply as (
    select 
        date
        , eligible_total as tvl
    from {{ ref("fact_m0_collateral_supply") }}
)
, treasury_collateral as (
    select date, yield_to_maturity as yield
    from {{ ref("fact_m0_daily_average_yields") }}
)
, mints as (
    select date, amount as mints
    from {{ ref("fact_m0_mints") }}
)
, burns as (
    select date, amount as burns
    from {{ ref("fact_m0_burns") }}
)

select
    date
    , circulating_supply_native
    , tvl
    , yield
    , mints
    , burns
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from owned_supply
left join collateral_supply using (date)
left join treasury_collateral using (date)
left join mints using (date)
left join burns using (date)
where true
{{ ez_metrics_incremental('date', backfill_date) }}