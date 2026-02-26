{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_M",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"]
    )
}}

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
qualify row_number() over (
    partition by upper(ticker), segment_label, concept_name
    order by created_at desc
) = 1
