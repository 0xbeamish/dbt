{{
    config(
        materialized="table",
        snowflake_warehouse="BITPAY",
        database="bitpay",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with bitpay_data as (
    select
        date::date as date,
        'ethereum' as chain,
        sum(transfer_volume) as transfer_volume
    from {{ ref("fact_bitpay_transfers") }}
    group by 1
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=['bitpay_data'],
        column_name='chain'
    ) }}
)

select
    date_spine.date,
    date_spine.chain,
    bitpay_data.transfer_volume
from date_spine
left join bitpay_data using (date, chain)