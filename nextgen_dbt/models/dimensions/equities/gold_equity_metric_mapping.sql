{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES"
    )
}}

/*
    Metric Mappings Dimension

    This model provides a standardized mapping from external data source
    metric names to Artemis-approved canonical metric keys and friendly names.

    Use this table to:
    1. Normalize metric names from different sources (CapIQ, SEC XBRL, etc.)
    2. Join financial metrics to get standardized labels
    3. Build consistent reports across different data providers

    Schema:
    - metric_key: Artemis canonical metric identifier (snake_case)
    - metric_friendly_name: Human-readable display name
    - original_metric_name: The metric name as it appears in the source
    - original_metric_name_lower: Lowercase version for case-insensitive matching
    - source: Data source identifier (spglobal_capiq, visible_alpha, etc.)
*/

select
    metric_key,
    metric_friendly_name,
    original_metric_name,
    lower(original_metric_name) as original_metric_name_lower,
    source,
    company_ticker,
    unit,
    description
from {{ ref('metric_mappings_seed') }}
