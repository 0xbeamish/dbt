-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="mapping_id",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"],
        group="nextgen_equities",
        snowflake_warehouse='EQUITIES_XS'
    )
}}

/*
    Consolidated metric name mappings from vendor seeds + Modal pipeline.

    Maps original vendor metric names to canonical Artemis metric keys
    with friendly names and units. Unions:
      1. vendor_metric_mapping_seed — hand-curated vendor mappings
      2. UNIVERSE_EQUITY_MAPPINGS — Modal pipeline mappings
*/

with vendor_mappings as (
    select
        original_metric_name,
        metric_key,
        source as mapping_source,
        company_ticker as ticker
    from {{ ref('vendor_metric_mapping_seed') }}
),

modal_mappings as (
    select
        concept_dimension as original_metric_name,
        metric_key,
        'modal_pipeline' as mapping_source,
        ticker
    from {{ source('DLT_METRIC_STANDARDIZATION', 'UNIVERSE_EQUITY_MAPPINGS') }}
    where concept_dimension is not null
      and metric_key is not null
),

all_mappings as (
    select * from vendor_mappings
    union all
    select * from modal_mappings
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
                else 3
            end
    ) = 1
)

select
    md5(lower(d.original_metric_name) || '||' || d.metric_key || '||' || coalesce(d.ticker, '')) as mapping_id,
    d.original_metric_name,
    d.metric_key,
    gem.metric_friendly_name,
    gem.unit,
    d.mapping_source,
    d.ticker
from deduped d
left join {{ ref('dim_equity_metrics') }} gem
    on d.metric_key = gem.metric_key
    and (gem.ticker = d.ticker or gem.ticker is null)
qualify row_number() over (
    partition by md5(lower(d.original_metric_name) || '||' || d.metric_key || '||' || coalesce(d.ticker, ''))
    order by gem.ticker nulls last
) = 1
