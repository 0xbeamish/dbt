{{
    config(
        materialized="table",
        snowflake_warehouse="developer",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select 
    repo_full_name
    , last_updated
    , version
    , update_status
    , forked_from
    , ecosystem_name
    , symbol 
from {{ source("STAGING", "core_ecosystemrepositories") }} as er
left join {{ source("STAGING", "core_ecosystems") }} as ecosystems  on er.ecosystem_id = ecosystems.id
