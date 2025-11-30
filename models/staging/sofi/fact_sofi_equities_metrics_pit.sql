{{ 
    config(
        materialized="table",
        snowflake_warehouse="SOFI"
    )
}}

select
    *
from {{ ref("fact_sofi_equities_metrics_all") }}
where to_variant($3) is not null
qualify row_number() over (
    order by period_end_date desc, date desc
) = 1