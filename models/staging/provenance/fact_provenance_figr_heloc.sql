{{ config(materialized="table", snowflake_warehouse="PROVENANCE") }}

select
    date::date as date
    , max(supply) as supply
    , max(account_count) as account_count
    , max(structures_count) as structures_count
    , max(total_securitization) as total_securitization
    , max(total_participation) as total_participation
    , max(total_warehoused) as total_warehoused
    , max(total_pools) as total_pools
    , max(total_unstructured) as total_unstructured
from {{ source('dlt_landing_figure_provenance_figr_heloc', 'raw_figure_provenance_figr_heloc') }}
where date is not null
group by date
order by date desc
