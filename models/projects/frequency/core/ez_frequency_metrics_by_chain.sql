{{
    config(
        materialized="table",
        snowflake_warehouse="FREQUENCY",
        database="frequency",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    fundamental_data as (
        select
            date,
            'frequency' as chain,
            txns,
            daa,
            fees_native
        from {{ ref("fact_frequency_fundamental_metrics") }}
    ),
    date_spine as (
        {{ custom_date_spine(ctes_list=['fundamental_data'], column_name='chain') }}
    )

select
    date_spine.date
    , date_spine.chain
    -- Standardized Metrics
    -- Chain Metrics
    , fundamental_data.txns as chain_txns
    , fundamental_data.daa as chain_dau
    -- Cash Flow Metrics
    , coalesce(fundamental_data.fees_native, 0) as ecosystem_revenue_native
from date_spine
left join fundamental_data using (date, chain)
