{{ config(materialized="table", snowflake_warehouse="FIGR_HELOC") }}

with pulse_latest as (
    select
        parse_json(source_json) as j
    from {{ source("PROD_LANDING", "raw_provenance_pulse_dump" ) }}
    order by extraction_date desc
    limit 1
)

, pulse_hits as (
    -- Recursively walk JSON tree & filter the metric we want
    select
        f.value as obj
    from pulse_latest,
         lateral flatten(input => j, recursive => true) f
    where f.value:"type"::string = 'LOAN_LEDGER_TOTAL_BALANCE_METRIC'
)

, pulse_extract as (
    select
        try_to_date(obj:"cache_date"::string) as date,
        obj:"data":"amount"::float       as amount
    from pulse_hits
    where date is not null
)

, stats_latest as (
    select max(extraction_date) as max_extraction
    from {{ source("PROD_LANDING", "raw_provenance_stats" ) }}
)

, stats_raw as (
    select
        parse_json(source_json) as json_array
    from {{ source("PROD_LANDING", "raw_provenance_stats" ) }} r
    join stats_latest l
      on r.extraction_date = l.max_extraction
)

, stats_elements as (
    select
        f.value as element
    from stats_raw,
         lateral flatten(input => json_array) f
)

, stats_loan_balance as (
    select
        element:timeSeriesInfo:name::string as name,
        element:records                     as records
    from stats_elements
    where element:timeSeriesInfo:name::string = 'Loan Balance'
)

, stats_flattened as (
    select
        value[0]::number as timestamp_ms,
        value[1]::float  as metric_value
    from stats_loan_balance,
         lateral flatten(input => records)
)

, stats_extract as (
    select
        to_date(to_timestamp_ntz(timestamp_ms / 1000)) as date,
        metric_value as amount
    from stats_flattened
    where date is not null
)

, all_dates as (
    select date from pulse_extract
    union
    select date from stats_extract
)

, combined as (
    select
        d.date,
        coalesce(p.amount, s.amount) as amount
    from all_dates d
    left join pulse_extract p on d.date = p.date
    left join stats_extract s on d.date = s.date
)

select
    date
    , max(amount) as amount
from combined
where amount is not null
group by date
order by date desc