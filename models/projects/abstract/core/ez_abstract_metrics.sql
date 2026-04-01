{{
    config(
        materialized="incremental",
        snowflake_warehouse="ABSTRACT",
        database="abstract",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with fundamental_metrics as (
    select *
    from {{ ref("fact_abstract_fundamental_metrics") }}
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'fundamental_metrics'
        ]
    ) }}
)

select
    date_spine.date
    , 'abstract' as artemis_id

    -- Standardized Metrics

    -- Usage Metrics
    , fundamental_metrics.txns as chain_txns
    , fundamental_metrics.txns as txns
    , fundamental_metrics.daa as chain_dau
    , fundamental_metrics.daa as dau

    -- Cash Flow Metrics
    , fundamental_metrics.fees
    , fundamental_metrics.fees_native
    , fundamental_metrics.cost as l1_fee_allocation
    , fundamental_metrics.cost_native as l1_fee_allocation_native
    , fundamental_metrics.revenue as foundation_fee_allocation
    , fundamental_metrics.revenue_native as foundation_fee_allocation_native

    -- Financial Metrics
    , fundamental_metrics.revenue as passive_revenue
    , fundamental_metrics.revenue as revenue
    , fundamental_metrics.revenue_native as revenue_native

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_metrics using (date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
and date_spine.date < to_date(sysdate())

