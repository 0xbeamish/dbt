{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities"],
        snowflake_warehouse='EQUITIES_XS'
    )
}}

/*
    Financial Metrics Override Table

    This model provides manually curated financial metrics for comps analysis,
    including both public equities and crypto protocols that may not be available
    in standard data sources.

    Source: comps_metric_override seed file
*/

select
    metric as metric_key,
    metric_friendly_name,
    ticker,
    try_cast(value as float) as value,
    date::date as metric_date,
    sector,
    unit
from {{ ref('comps_metric_override') }}
where try_cast(value as float) is not null
