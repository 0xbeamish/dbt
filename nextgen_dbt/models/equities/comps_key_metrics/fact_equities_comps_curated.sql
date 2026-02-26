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
    comp_ticker,
    comp_name,
    is_public::boolean as is_public,
    rank_position,
    overall_score,
    inclusion_rationale,
    created_at
from {{ source('DLT_COMPS_PIPELINE', 'RAW_ARTEMIS_COMPS_CURATED_COMPS') }}
qualify row_number() over (
    partition by upper(ticker), segment_label, comp_ticker
    order by created_at desc
) = 1
