{{
    config(
        materialized="table",
        snowflake_warehouse="developer",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select 
    ecosystem_name,
    subecosystem_name
from {{ source("STAGING", "core_subecosystems") }}
left join {{ source("STAGING", "core_ecosystems") }} on core_subecosystems.ecosystem_id = core_ecosystems.id
