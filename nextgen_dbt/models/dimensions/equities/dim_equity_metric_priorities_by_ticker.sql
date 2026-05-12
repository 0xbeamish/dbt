{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES",
        snowflake_warehouse="EQUITIES_S",
        tags=["nextgen_equities_weekly", "ai_agent_enabled"],
        group="nextgen_equities_weekly"
    )
}}

/*
    Per-ticker metric display priorities.

    Reads from the Modal pipeline's metric priorities table and deduplicates
    to one priority per (ticker, artemis_metric), keeping the most recent load.
    Manual seed overrides (artemis_equity_metric_priorities_override_seed) take
    priority: they update existing rows or insert net-new rows.

    Source: DLT_LANDING.EQUITIES_METRIC_PRIORITIES.EQUITIES_METRIC_PRIORITIES
          + ref('artemis_equity_metric_priorities_override_seed')
*/

with raw as (
    select
        ticker,
        artemis_metric,
        priority,
        0 as _source_priority
    from {{ source('DLT_METRIC_PRIORITIES', 'EQUITIES_METRIC_PRIORITIES') }}
    where ticker is not null
      and artemis_metric is not null
    qualify _dlt_load_id = max(_dlt_load_id) over (partition by ticker)
),

overrides as (
    select
        ticker,
        artemis_metric,
        priority,
        1 as _source_priority
    from {{ ref('artemis_equity_metric_priorities_override_seed') }}
),

combined as (
    select * from raw
    union all
    select * from overrides
)

select
    md5(
        c.ticker
        || '|'
        || c.artemis_metric
    ) as artemis_metric_priority_id,
    c.ticker,
    c.artemis_metric,
    c.priority
from combined c
qualify row_number() over (
    partition by c.ticker, c.artemis_metric
    order by c._source_priority desc
) = 1
