{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
    )
}}

with dagster_source as (
    select
        to_date(t.extraction_date) as date,
        f.value:"asset"::string as symbol,
        f.value:"open_interest_usd"::float as open_interest,
        f.value:"funding"::float as funding_rate
    from {{ source("PROD_LANDING", "raw_hyperliquid_oi_custom_dexes") }} t,
        lateral flatten(input => parse_json(t.source_json)) f
    QUALIFY t.extraction_date = MAX(t.extraction_date)
        OVER (PARTITION BY TO_DATE(t.extraction_date))
)

, dlt_source as (
    select
        date::date as date,
        coin as symbol,
        open_interest_usd::float as open_interest,
        funding_1hr as funding_rate
    from {{ source("RAW_HL_DAILY_OI_FUNDING", "RAW_HL_DAILY_OI_FUNDING") }}
    where coin like '%:%'
    and date::date >= '2025-11-24'
)

-- FlowScan backfill: covers 2025-10-13 -> 2025-11-23 when neither the dagster
-- nor dlt source had begun capturing OI yet. Gated to date < '2025-11-24' so
-- it never overrides the operator-grade sources once they kick in. FlowScan
-- does not expose funding_rate, so we only contribute open_interest here.
, flowscan_source as (
    select
        date::date as date,
        case dex
            when 'XYZ'       then 'xyz'
            when 'VNTL'      then 'vntl'
            when 'FLX'       then 'flx'
            when 'Hyena'     then 'hyna'
            when 'KM'        then 'km'
            when 'Dreamcash' then 'cash'
            when 'Paragon'   then 'para'
        end || ':' || symbol as symbol,
        open_interest::float as open_interest,
        cast(null as float) as funding_rate
    from {{ source("HYPERLIQUID_HIP3", "DAILY_MARKET_METRICS") }}
    where date::date < '2025-11-24'
      and open_interest > 0
      and dex in ('XYZ', 'VNTL', 'FLX', 'Hyena', 'KM', 'Dreamcash', 'Paragon')
)

, all_date_symbols as (
    select distinct date, symbol from dagster_source
    union
    select distinct date, symbol from dlt_source
    union
    select distinct date, symbol from flowscan_source
)

select
    ds.date,
    ds.symbol,
    coalesce(d.open_interest, dlt.open_interest, fs.open_interest) as open_interest,
    coalesce(d.funding_rate, dlt.funding_rate) as funding_rate
from all_date_symbols ds
left join dagster_source d
    on ds.date = d.date and ds.symbol = d.symbol
left join dlt_source dlt
    on ds.date = dlt.date and ds.symbol = dlt.symbol
left join flowscan_source fs
    on ds.date = fs.date and ds.symbol = fs.symbol
