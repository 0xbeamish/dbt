{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_XS",
        schema="EQUITIES",
        tags=["nextgen_equities"]
    )
}}

with historical as (
    select
        date,
        ticker,
        close,
        high,
        low,
        volume
    from {{ ref('gold_equities_price_historical_data') }}
),

snapshot as (
    select
        date,
        ticker,
        day_close as close,
        day_high as high,
        day_low as low,
        day_volume as volume
    from {{ ref('gold_equities_price_snapshot_data') }}
)

select * from historical
union all
select * from snapshot
where not exists (
    select 1 from historical h
    where h.date = snapshot.date
    and h.ticker = snapshot.ticker
)
