{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="mapping_id",
        on_schema_change="append_new_columns",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"],
        group="dimensions"
    )
}}

/*
    Consolidated metric name mappings from vendor seeds.

    Maps original vendor metric names to canonical Artemis metric keys
    with friendly names and units.
*/

with vendor_mappings as (
    select
        original_metric_name,
        metric_key,
        source as mapping_source,
        company_ticker as ticker
    from {{ ref('vendor_metric_mapping_seed') }}
),

deduped as (
    select
        original_metric_name,
        metric_key,
        mapping_source,
        ticker
    from vendor_mappings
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
