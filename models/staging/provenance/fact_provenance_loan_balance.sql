{{ config(materialized="table", snowflake_warehouse="PROVENANCE") }}

select
    date::date as date
    , max(amount) as loan_balance
from {{ source('dlt_landing_figure_provenance_loan_total_balance', 'raw_figure_provenance_loan_total_balance') }}
where date is not null
group by date
order by date desc
