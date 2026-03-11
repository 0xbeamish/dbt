{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"],
        group="dimensions"
    )
}}

/*
    Consolidated metric name mappings from all sources.

    Maps original vendor/extraction metric names to canonical Artemis metric keys
    with friendly names and units. Unions:
      1. vendor_metric_mapping_seed — hand-curated string-based vendor mappings
      2. RAW_ARTEMIS_COMPS_METRIC_MAPPINGS — LLM-matched CapIQ mappings from comps pipeline
      3. METRIC_RECONCILIATION_RESULTS — reconciliation of IR extraction names to CapIQ/VA
*/

with vendor_mappings as (
    select
        original_metric_name,
        metric_key,
        source as mapping_source,
        company_ticker as ticker
    from {{ ref('vendor_metric_mapping_seed') }}
),

comps_mappings as (
    select
        capiq_metric_name as original_metric_name,
        metric_key,
        'comps_pipeline' as mapping_source,
        ticker
    from {{ source('DLT_COMPS_PIPELINE', 'RAW_ARTEMIS_COMPS_METRIC_MAPPINGS') }}
    where capiq_metric_name is not null
      and metric_key is not null
),

reconciliation_mappings as (
    select
        internal_label as original_metric_name,
        capiq_metric_name as metric_key,
        'metric_reconciliation' as mapping_source,
        ticker
    from {{ source('DLT_METRIC_RECONCILIATION', 'METRIC_RECONCILIATION_RESULTS') }}
    where classification in ('confirmed_match', 'likely_match')
      and internal_label is not null
      and capiq_metric_name is not null
),

all_mappings as (
    select * from vendor_mappings
    union all
    select * from comps_mappings
    union all
    select * from reconciliation_mappings
),

deduped as (
    select
        original_metric_name,
        metric_key,
        mapping_source,
        ticker
    from all_mappings
    qualify row_number() over (
        partition by lower(original_metric_name), metric_key, coalesce(ticker, '')
        order by
            case mapping_source
                when 'spglobal_capiq' then 1
                when 'visible_alpha' then 2
                when 'comps_pipeline' then 3
                when 'metric_reconciliation' then 4
                when 'ir_extract' then 5
                else 6
            end
    ) = 1
)

select
    d.original_metric_name,
    d.metric_key,
    gem.metric_friendly_name,
    gem.unit,
    d.mapping_source,
    d.ticker
from deduped d
left join {{ ref('dim_equity_metrics') }} gem
    on d.metric_key = gem.metric_key
