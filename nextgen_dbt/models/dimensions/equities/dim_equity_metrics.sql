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

with seed as (
    select
        metric_key,
        null::varchar as ticker,
        metric_friendly_name,
        unit,
        description,
        1 as source_priority
    from {{ ref('artemis_equity_metrics_seed') }}
),

universe as (
    select
        metric_key,
        ticker,
        metric_friendly_name,
        unit,
        description,
        2 as source_priority
    from {{ source('DLT_METRIC_STANDARDIZATION', 'UNIVERSE_EQUITY_METRICS') }}
),

all_metrics as (
    select * from seed
    union all
    select * from universe
)

select
    metric_key,
    ticker,
    metric_friendly_name,
    unit,
    description
from all_metrics
qualify row_number() over (
    partition by metric_key, coalesce(ticker, '')
    order by source_priority
) = 1
