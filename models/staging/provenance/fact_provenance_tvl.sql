{{ config(materialized="table", snowflake_warehouse="PROVENANCE") }}

with dlt_tvl as (
    select
        date::date as date
        , max(tvl_usd) as tvl
    from {{ source('dlt_landing_figure_provenance_tvl', 'raw_figure_provenance_tvl') }}
    where date is not null
    group by date
)

, prod_landing_json as (
    select
        parse_json(source_json) as json_data
    from {{ source('PROD_LANDING', 'raw_provenance_stats') }}
    order by extraction_date desc
    limit 1
)

, prod_landing_time_series as (
    select
        f.value as time_series_obj
    from prod_landing_json,
    lateral flatten(input => json_data) f
    where f.value:timeSeriesInfo:name::string = 'Tvl'
)

, prod_landing_tvl as (
    select
        to_date(to_timestamp(rec.value[0]::bigint / 1000)) as date
        , max(rec.value[1]::float) as tvl
    from prod_landing_time_series,
    lateral flatten(input => time_series_obj:records) rec
    where rec.value[0] is not null
    group by date
)

, combined_tvl as (
    select
        date
        , coalesce(dlt.tvl, prod.tvl) as tvl
    from (
        select distinct date from dlt_tvl
        union
        select distinct date from prod_landing_tvl
    ) all_dates
    left join dlt_tvl dlt using (date)
    left join prod_landing_tvl prod using (date)
    where coalesce(dlt.tvl, prod.tvl) is not null
)

, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date >= (select min(date) from combined_tvl)
      and date < to_date(sysdate())
)

select
    ds.date
    , last_value(ct.tvl ignore nulls) over (
        order by ds.date
        rows between unbounded preceding and current row
    ) as tvl
from date_spine ds
left join combined_tvl ct on ds.date = ct.date
order by date desc
