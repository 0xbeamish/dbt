{{
    config(
        materialized="table",
        snowflake_warehouse="GNOSISPAY",
        database="gnosispay",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        enabled=false,
    )
}}

with
    transfer_data as (
        select
            date::date as date,
            'optimism' as chain,
            sum(transfer_volume) as transfer_volume
        from {{ ref('fact_gnosispay_transfers') }}
        group by 1, 2
    ),
    date_spine as (
        {{ custom_date_spine(ctes_list=['transfer_data'], column_name='chain') }}
    )

select
    date_spine.date,
    date_spine.chain,
    transfer_data.transfer_volume
from date_spine
left join transfer_data using (date, chain)
