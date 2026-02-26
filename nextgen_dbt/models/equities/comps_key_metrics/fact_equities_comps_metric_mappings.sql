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
    metric_key,
    display_name,
    tier,
    capiq_metric_name,
    capiq_data_item_id,
    source_system,
    match_method,
    match_confidence,
    created_at
from {{ source('DLT_COMPS_PIPELINE', 'RAW_ARTEMIS_COMPS_METRIC_MAPPINGS') }}
qualify row_number() over (
    partition by upper(ticker), segment_label, metric_key
    order by created_at desc
) = 1
