{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES",
        snowflake_warehouse="EQUITIES_S",
        tags=["nextgen_equities", "ai_agent_enabled"],
        group="nextgen_equities"
    )
}}

/*
    Per-ticker metric display priorities.

    Reads from the Modal pipeline's metric priorities table and deduplicates
    to one priority per (ticker, artemis_metric), keeping the most recent load.

    Source: DLT_LANDING.EQUITIES_METRIC_PRIORITIES.EQUITIES_METRIC_PRIORITIES
*/

with raw as (
    select
        ticker,
        artemis_metric,
        priority,
        _dlt_load_id
    from {{ source('DLT_METRIC_PRIORITIES', 'EQUITIES_METRIC_PRIORITIES') }}
    where ticker is not null
      and artemis_metric is not null
)

select
    md5(
        r.ticker
        || '|'
        || r.artemis_metric
    ) as artemis_metric_priority_id,
    r.ticker,
    r.artemis_metric,
    r.priority
from raw r
qualify row_number() over (
    partition by r.ticker, r.artemis_metric
    order by r._dlt_load_id desc
) = 1
