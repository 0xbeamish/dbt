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
    Gold Equity Metrics Dimension

    Canonical list of all equity metrics with their metadata.
    This is the single source of truth for metric definitions.

    Schema:
    - metric_key: Artemis canonical metric identifier (snake_case)
    - metric_friendly_name: Human-readable display name
    - unit: Unit of measurement (currency, percentage, nominal)
    - description: Optional description of the metric
*/

select
    metric_key,
    metric_friendly_name,
    unit,
    description
from {{ ref('artemis_equity_metrics_seed') }}
