{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"]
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
)

select
    e.*,
    mm.artemis_metric
from estimates e
left join metric_mapping mm
    on lower(e.metric_standardized) = mm.metric_standardized_lower
qualify row_number() over (
    partition by e.unique_id
    order by e.num_analysts desc nulls last
) = 1
