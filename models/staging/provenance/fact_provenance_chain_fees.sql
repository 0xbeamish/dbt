{{ config(materialized="table", snowflake_warehouse="PROVENANCE") }}

select
    date::date as date
    , max(amount) as fees
from {{ source('dlt_landing_figure_provenance_chain_fees', 'raw_figure_provenance_chain_fees') }}
where date is not null
group by date
order by date desc
