{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="EQUITIES",
        tags=["nextgen_equities_weekly", "ai_agent_enabled"],
        group="nextgen_equities_weekly"
    )
}}

/*
    Per-ticker key metrics list derived from comps-aligned metrics.

    For each ticker, aggregates the artemis_metric from metric_mappings
    (overall segment only, where a mapping exists) into an ordered array.
    Manual seed overrides take priority over derived values.

    Source: ref('fact_equities_comps_aligned_metrics')
          + ref('artemis_equity_key_metrics_override_seed')
*/

with derived as (
    select
        upper(m.ticker) as ticker,
        array_agg(
            upper(m.metric_mappings[m.ticker]['artemis_metric']::string)
        ) within group (order by m.sort_order asc) as key_metrics,
        0 as _source_priority
    from {{ ref('fact_equities_comps_aligned_metrics') }} m
    where m.segment_label = 'overall'
      and m.metric_mappings[m.ticker] is not null
    group by upper(m.ticker)
),

overrides as (
    select
        upper(ticker) as ticker,
        split(upper(key_metrics), ',') as key_metrics,
        1 as _source_priority
    from {{ ref('artemis_equity_key_metrics_override_seed') }}
),

combined as (
    select * from derived
    union all
    select * from overrides
)

select
    ticker,
    key_metrics
from combined
qualify row_number() over (
    partition by ticker
    order by _source_priority desc
) = 1
