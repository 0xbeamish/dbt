{{ 
    config(
        materialized="table",
        snowflake_warehouse="CHARLES_SCHWAB"
    )
}}

select *
from {{ ref("fact_charles_schwab_equities_metrics_all") }}
where to_variant($4) is not null
qualify row_number() over (
    order by period_end_date desc, date desc
) = 1
