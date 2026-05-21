{{
    config(
        materialized="table",
        snowflake_warehouse="developer",
        database="RESULTS",
        schema="EZ_METRICS",
    )
}}

select 
    date
    , ecosystem_name
    , val
from {{ source("STAGING", "core_weeklydevscoreecosystemwithoutforks") }} as devs
left join {{ source("STAGING", "core_ecosystems") }} as ecosystems on devs.ecosystem_id = ecosystems.id
where 
    date <= {{ latest_developer_data_date() }}
