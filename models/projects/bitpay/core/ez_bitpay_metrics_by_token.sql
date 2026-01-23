{{
    config(
        materialized="table",
        snowflake_warehouse="BITPAY",
        database="bitpay",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics"],
    )
}}

with bitpay_transfers as (
    select
        date::date as date,
        token,
        sum(transfer_volume) as transfer_volume
    from {{ ref("fact_bitpay_transfers") }}
    group by 1, 2
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['bitpay_transfers'], column_name='token') }}
)

select
    date_spine.date,
    date_spine.token,
    bitpay_transfers.transfer_volume
from date_spine
left join bitpay_transfers using (date, token)