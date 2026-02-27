{{
    config(
        materialized="table",
        snowflake_warehouse="FIGURE_TECHNOLOGIES"
    )
}}

with raw_data as (
    select
        date::date as date
        , base as currency
        , amount as daily_disbursements_usd
        , trend__change_quantity as daily_net_change_usd
        , trend__previous_quantity as previous_balance_usd
        , trend__type as trend_direction
        , trend__percentage as change_pct
    from {{ source('dlt_landing_figure', 'raw_figure_loan_disbursements') }}
    where base = 'USD'
)

select
    date
    , daily_disbursements_usd
    , daily_net_change_usd as daily_loan_net_change_usd
    , change_pct as balance_change_pct
from raw_data
where date is not null
order by date
