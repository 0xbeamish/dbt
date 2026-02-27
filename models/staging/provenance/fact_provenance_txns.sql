{{ config(materialized="table", snowflake_warehouse="PROVENANCE") }}

select
    date::date as date
    , max(value) as txns
from {{ source('dlt_landing_figure_provenance_transaction_volume', 'raw_figure_provenance_transaction_volume') }}
where date is not null
group by date
order by date desc
