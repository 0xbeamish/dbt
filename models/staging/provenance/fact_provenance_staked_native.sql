{{ config(materialized="table", snowflake_warehouse="PROVENANCE") }}

select
    date::date as date
    , max(amount) as staked_native
from {{ source('dlt_landing_figure_provenance_hash_staked', 'raw_figure_provenance_hash_staked') }}
where date is not null
group by date
order by date desc
