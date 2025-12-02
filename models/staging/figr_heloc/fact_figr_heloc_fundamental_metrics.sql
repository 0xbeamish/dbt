{{ config(materialized="table", snowflake_warehouse="FIGR_HELOC") }}

with loan_count as (
    select 
        date
        , amount as loan_count
    from {{ ref("fact_figr_heloc_loan_count") }}
)
, loan_balance as (
    select 
        date
        , amount as loan_balance
    from {{ ref("fact_figr_heloc_loan_balance") }}
)
, loan_disbursements as (
    select 
        date
        , amount as loan_disbursements
    from {{ ref("fact_figr_heloc_loan_disbursements") }}
)
, loan_disbursements_count as (
    select 
        date
        , amount as loan_disbursements_count
    from {{ ref("fact_figr_heloc_loan_disbursements_count") }}
)
, loan_payments_count as (
    select 
        date
        , amount as loan_payments_count
    from {{ ref("fact_figr_heloc_loan_payments_count") }}
)
, loan_payments as (
    select 
        date
        , amount as loan_payments
    from {{ ref("fact_figr_heloc_loan_payments") }}
)
, circulating_supply as (
    select 
        date
        , amount as circulating_supply
    from {{ ref("fact_figr_heloc_circulating_supply") }}
)
, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date between (select min(date) from loan_count) and to_date(sysdate())
)
select
    date
    , loan_count
    , loan_balance
    , loan_disbursements
    , loan_disbursements_count
    , loan_payments_count
    , loan_payments
    , circulating_supply
from date_spine
left join loan_count using (date)
left join loan_balance using (date)
left join loan_disbursements using (date)
left join loan_disbursements_count using (date)
left join loan_payments_count using (date)
left join loan_payments using (date)
left join circulating_supply using (date)
where date < to_date(sysdate())