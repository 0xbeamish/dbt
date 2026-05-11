{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_M",
        schema="EQUITIES",
        tags=["nextgen_equities_weekly", "ai_agent_enabled"],
        group="nextgen_equities_weekly"
    )
}}

with base as (
    select
        id,
        run_id,
        ticker,
        segment_label,
        concept_name,
        concept_description,
        unit,
        coverage_pct,
        parse_json(metric_mappings_json) as metric_mappings,
        sort_order,
        created_at
    from {{ source('DLT_COMPS_PIPELINE', 'RAW_ARTEMIS_COMPS_ALIGNED_METRICS') }}
    qualify created_at = max(created_at) over (partition by upper(ticker))
),

manual_overrides as (
    select
        ticker,
        segment_label,
        concept_name,
        try_parse_json(metric_mappings) as metric_mappings
    from {{ ref('comps_aligned_metrics_override_seed') }}
),

{# ── Apply overrides to existing rows, add net-new override rows ── #}
base_with_overrides as (
    select
        b.id,
        b.run_id,
        b.ticker,
        b.segment_label,
        b.concept_name,
        coalesce(b.concept_description, b.concept_name) as concept_description,
        b.unit,
        b.coverage_pct,
        coalesce(mo.metric_mappings, b.metric_mappings) as metric_mappings,
        b.sort_order,
        b.created_at,
        0 as _is_override
    from base b
    left join manual_overrides mo
        on b.ticker = mo.ticker
        and b.segment_label = mo.segment_label
        and b.concept_name = mo.concept_name
),

override_net_new as (
    select
        null::number as id,
        null::text as run_id,
        mo.ticker,
        mo.segment_label,
        mo.concept_name,
        mo.concept_name as concept_description,
        null::text as unit,
        null::float as coverage_pct,
        mo.metric_mappings,
        null::number as sort_order,
        current_timestamp() as created_at,
        1 as _is_override
    from manual_overrides mo
    left join base b
        on mo.ticker = b.ticker
        and mo.segment_label = b.segment_label
        and mo.concept_name = b.concept_name
    where b.ticker is null
),

combined as (
    select * from base_with_overrides
    union all
    select * from override_net_new
)

select
    id,
    run_id,
    ticker,
    segment_label,
    concept_name,
    concept_description,
    unit,
    coverage_pct,
    metric_mappings,
    sort_order,
    created_at
from combined
