{{ config(materialized="table", snowflake_warehouse="PROVENANCE") }}

select
    date::date as date
    , max(value) as dau
from {{ source('dlt_landing_figure_provenance_participants', 'raw_figure_provenance_participants') }}
where date is not null
group by date
order by date desc
