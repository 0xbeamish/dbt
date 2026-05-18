{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities_weekly", "ai_agent_enabled"],
        group="nextgen_equities_weekly",
        snowflake_warehouse='EQUITIES_XS'
    )
}}

with estimates as (
    select * from {{ ref('fact_equities_prestandardized_estimates') }}
),

metric_mapping as (
    select
        lower(metric_standardized) as metric_standardized_lower,
        artemis_metric,
        count(*) as freq
    from {{ source('EQUITIES_ESTIMATE_METRIC_MAPPING', 'EQUITIES_ESTIMATE_METRIC_MAPPING') }}
    where artemis_metric is not null
    group by 1, 2
    qualify row_number() over (
        partition by metric_standardized_lower
        order by freq desc
    ) = 1
),

mapped as (
    select
        e.*,
        coalesce(mm.artemis_metric,
            case lower(e.metric_standardized)
                when 'target_price' then 'target_price'
            end
        ) as artemis_metric
    from estimates e
    left join metric_mapping mm
        on lower(e.metric_standardized) = mm.metric_standardized_lower
),

/*
Tiered prioritization for metric_standardized values that map to the same artemis_metric.
Tier 1 = most preferred, tier 2 = next, tier 3 = next. Metrics not in the seed
are assigned tier 999 (least preferred).

Dedup heuristics (applied per cik + artemis_metric + fiscal_period + fiscal_year + period_type):
  1. Lower tier wins.
  2. Among same tier, prefer higher num_analysts.
*/
metric_priority as (
    select
        metric_standardized,
        metric_key,
        tier
    from {{ ref('estimates_metric_priority_seed') }}
)

select m.*
from mapped m
left join metric_priority mp
    on m.metric_standardized = mp.metric_standardized
    and m.artemis_metric = mp.metric_key
qualify row_number() over (
    partition by m.cik, m.artemis_metric, m.fiscal_period, m.fiscal_year, m.period_type
    order by
        coalesce(mp.tier, 999),
        m.estimate_date desc nulls last,  {# prefer latest consensus snapshot (critical for Non-Periodic metrics like target_price) #}
        m.num_analysts desc nulls last
) = 1
