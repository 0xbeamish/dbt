{{
    config(
        materialized="table",
        snowflake_warehouse="BITPAY",
        database="bitpay",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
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
left join bitpay_transfers
    on date_spine.date = bitpay_transfers.date
    and date_spine.token = bitpay_transfers.token
where {{ filter_null_metrics(['bitpay_transfers']) }}