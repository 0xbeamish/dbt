{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["metric_key", "ticker"],
        on_schema_change="append_new_columns",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"],
        group="dimensions"
    )
}}

/*
    Gold Equity Metrics Dimension

    Canonical list of all equity metrics with their metadata.
    Ticker column included for downstream use — populated by the Modal pipeline,
    not by dbt.

    Schema:
    - metric_key: Artemis canonical metric identifier (snake_case)
    - ticker: Equity ticker (populated externally by Modal pipeline)
    - metric_friendly_name: Human-readable display name
    - unit: Unit of measurement (currency, percentage, nominal)
    - description: Optional description of the metric
*/

select
    metric_key,
    null::varchar as ticker,
    metric_friendly_name,
    unit,
    description
from {{ ref('artemis_equity_metrics_seed') }}

union all

select
    metric_key,
    ticker,
    metric_friendly_name,
    unit,
    description
from {{ source('DLT_METRIC_STANDARDIZATION', 'UNIVERSE_EQUITY_METRICS') }}
where ticker is not null
