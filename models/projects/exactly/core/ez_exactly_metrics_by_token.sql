{{
    config(
        materialized="table",
        snowflake_warehouse="EXACTLY",
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with exactly_transfers as (
    select
        date::date as date,
        token,
        sum(transfer_volume) as transfer_volume
    from {{ ref("fact_exactly_transfers") }}
    group by 1, 2
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['exactly_transfers'], column_name='token') }}
)

select
    date_spine.date,
    date_spine.token,
    exactly_transfers.transfer_volume
from date_spine
left join exactly_transfers
    on date_spine.date = exactly_transfers.date
    and date_spine.token = exactly_transfers.token
where {{ filter_null_metrics(['exactly_transfers']) }}