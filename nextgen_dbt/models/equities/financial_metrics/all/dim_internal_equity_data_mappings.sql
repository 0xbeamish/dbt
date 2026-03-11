{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"]
    )
}}

/*
    Live mapping registry: INTERNAL_EQUITY_DATA_MAPPINGS.

    Maps raw metric names to canonical metric_keys. Populated by:
      - seed_mapping_table (vendor seeds, comps pipeline, metric reconciliation)
      - financial_metric_extractor (LLM auto-mapping, snake_case fallback)
      - admin UI (manual edits)

    Deduped so ticker-specific mappings override globals, highest confidence wins.
*/

with mappings as (
    select
        raw_metric_name,
        metric_key,
        source,
        ticker,
        confidence,
        mapping_method,
        created_at
    from {{ source('ARTEMIS_MAPPINGS', 'INTERNAL_EQUITY_DATA_MAPPINGS') }}
    where raw_metric_name is not null
      and metric_key is not null
),

deduped as (
    select *
    from mappings
    qualify row_number() over (
        partition by lower(raw_metric_name), coalesce(ticker, '')
        order by
            case when ticker is not null then 0 else 1 end,
            confidence desc,
            created_at desc
    ) = 1
)

select
    d.raw_metric_name,
    d.metric_key,
    gem.metric_friendly_name,
    gem.unit,
    d.source,
    d.ticker,
    d.confidence,
    d.mapping_method,
    d.created_at
from deduped d
left join {{ ref('dim_equity_metrics') }} gem
    on d.metric_key = gem.metric_key
