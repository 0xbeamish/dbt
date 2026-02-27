{{ config(materialized="table", snowflake_warehouse="PROVENANCE") }}

select
    date::date as date
    , max(amount) as loan_payments
from {{ source('dlt_landing_figure_provenance_loan_payments', 'raw_figure_provenance_loan_payments') }}
where date is not null
group by date
order by date desc
