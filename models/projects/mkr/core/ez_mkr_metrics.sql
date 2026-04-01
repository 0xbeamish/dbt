{{
    config( 
        materialized="incremental",
        snowflake_warehouse="MKR",
        database="mkr",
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

-- This model only exists to display MKR token related metrics like supply, price, etc.
-- Fundamentals like revenue are in the ez_maker_metrics model. Also, SKY token data is in the ez_maker_metrics model. 

{% set backfill_date = var("backfill_date", None) %}

with supply_data as (
    select
        date
        , sum(issued_supply_mkr) as mkr_total_supply
        , sum(issued_supply_mkr) as mkr_outstanding_supply
        , sum(circulating_supply_mkr) as mkr_circulating_supply
    from {{ ref("fact_maker_supply_data")}}
    group by date
)
, mkr_flap_burns as (
    select
        date
        , sum(mkr_burned) as mkr_flap_burns -- Burns from Flap Auctions
    from {{ ref("fact_maker_mkr_flap_burns")}}
    group by date
)
, mkr_burns as (
    select
        date
        , sum(mkr_minted) as mkr_total_minted
        , sum(mkr_burned) as mkr_total_burned -- Burns from Flap Auctions and (primarily) from the conversion of MKR to SKY
    from {{ ref("fact_mkr_total_supply")}}
    group by date
)
, price_data as (
    {{ get_coingecko_metrics("maker") }}
)
, date_spine as (
    select
        date
    from {{ ref("dim_date_spine") }}
    where date between '2017-11-25' and to_date(sysdate())
)
select
    d.date
    , 'mkr' as artemis_id

    -- Standardized metrics
    , price_data.price as price
    , price_data.fdmc as fdmc
    , price_data.market_cap as market_cap
    , price_data.token_volume as token_volume
    
    -- Usage Metrics
    , mkr_total_supply as total_supply_native
    , mkr_outstanding_supply as outstanding_supply_native
    , mkr_circulating_supply as circulating_supply_native 
    , mkr_burns.mkr_total_burned as burns_native
    , mkr_burns.mkr_total_minted as mints_native

    -- Bespoke Metrics
    , mkr_flap_burns.mkr_flap_burns as mkr_flap_burns_native

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine d
left join supply_data using (date)
left join price_data using (date)
left join mkr_flap_burns using (date)
left join mkr_burns using (date)
where true
{{ ez_metrics_incremental('date', backfill_date) }}

    