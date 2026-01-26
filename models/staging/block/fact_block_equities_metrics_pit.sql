{{
    config(
        materialized="table",
        snowflake_warehouse="BLOCK"
    )
}}

select *
from {{ ref("fact_block_equities_metrics_all") }}
where loss_income_before_income_taxes is not null
qualify row_number() over (
    order by period_end_date desc, date desc
) = 1
