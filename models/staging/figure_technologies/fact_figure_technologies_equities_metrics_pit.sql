{{
    config(
        materialized="table",
        snowflake_warehouse="FIGURE_TECHNOLOGIES"
    )
}}

select *
from {{ ref("fact_figure_technologies_equities_metrics_all") }}
where to_variant($4) is not null
qualify row_number() over (
    order by period_end_date desc, date desc
) = 1
