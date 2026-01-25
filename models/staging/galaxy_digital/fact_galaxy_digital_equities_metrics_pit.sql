{{ 
    config(
        materialized="table",
        snowflake_warehouse="GALAXY_DIGITAL"
    )
}}

select *
from {{ ref("fact_galaxy_digital_equities_metrics_all") }}
where to_variant($4) is not null
qualify row_number() over (
    order by period_end_date desc, date desc
) = 1