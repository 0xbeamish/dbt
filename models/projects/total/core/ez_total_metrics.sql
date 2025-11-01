{{
    config(
        materialized='incremental',
        snowflake_warehouse='TOTAL',
        database='total',
        schema='core',
        alias='ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with 
    total_ybs_supply as (
        select 
            date,
            total_ybs_supply
        from {{ ref('fact_total_ybs_mcap') }}
    )
    , cev_volume as (
        select
            date
            , sum(volume_usd) as spot_volume
        from {{ ref("fact_centralized_exchange_ohlcv_usd_priced") }}
        group by 1
    )
    , perp_volume as (
        select
            date
            , sum(volume_usd) as perp_volume
        from {{ ref("fact_centralized_exchange_futures_ohlcv_usd_priced") }}
        group by 1
    )
select 
    date
    , total_ybs_supply
    , spot_volume
    , perp_volume

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from total_ybs_supply
full outer join cev_volume using (date)
full outer join perp_volume using (date)
where true
{{ ez_metrics_incremental('date', backfill_date) }}
and date < to_date(sysdate())
