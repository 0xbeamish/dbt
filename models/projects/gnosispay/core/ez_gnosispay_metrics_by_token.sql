{{
    config(
        materialized="table",
        snowflake_warehouse="GNOSISPAY",
        database="gnosispay",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        enabled=false,
    )
}}

with gnosispay_transfers as (
    select
        date::date as date,
        token,
        sum(transfer_volume) as transfer_volume
    from {{ ref('fact_gnosispay_transfers') }}
    group by 1, 2
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['gnosispay_transfers'], column_name='token') }}
)

select
    date_spine.date,
    date_spine.token,
    gnosispay_transfers.transfer_volume
from date_spine
left join gnosispay_transfers
    on date_spine.date = gnosispay_transfers.date
    and date_spine.token = gnosispay_transfers.token
where {{ filter_null_metrics(['gnosispay_transfers']) }}
