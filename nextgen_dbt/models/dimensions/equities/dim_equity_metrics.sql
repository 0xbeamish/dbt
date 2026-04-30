-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="artemis_metric_id",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"],
        group="nextgen_equities",
        snowflake_warehouse='EQUITIES_XS'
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
    - currency_type: Currency denomination derived from dim_equity_companies for currency-unit metrics
    - description: Optional description of the metric
*/

with seed as (
    select
        metric_key,
        null::varchar as ticker,
        metric_friendly_name,
        unit,
        null::varchar as currency_type,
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
        currency_type,
        description,
        2 as source_priority
    from {{ source('DLT_METRIC_STANDARDIZATION', 'UNIVERSE_EQUITY_METRICS') }}
),

all_metrics as (
    select * from seed
    union all
    select * from universe
),

deduped as (
    select *
    from all_metrics
    qualify row_number() over (
        partition by metric_key, coalesce(ticker, '')
        order by source_priority
    ) = 1
),

dim_companies as (
    select ticker, currency_type
    from {{ ref('dim_equity_companies') }}
    where currency_type is not null
),

{# ── Canonical units from the metric units pipeline ── #}
canonical_units as (
    select metric_key, unit
    from {{ source('DLT_METRIC_UNITS', 'EQUITIES_METRIC_UNITS') }}
    where _dlt_load_id = (
        select max(_dlt_load_id)
        from {{ source('DLT_METRIC_UNITS', 'EQUITIES_METRIC_UNITS') }}
    )
    and unit is not null
    qualify row_number() over (
        partition by metric_key
        order by metric_key
    ) = 1
)

select
    md5(
        d.metric_key
        || '|'
        || coalesce(d.ticker, '__null__')
    ) as artemis_metric_id,
    d.metric_key,
    d.ticker,
    d.metric_friendly_name,
    coalesce(cu.unit, d.unit, 'nominal') as unit,
    case
        when lower(coalesce(cu.unit, d.unit)) = 'currency' and d.ticker is not null
        then coalesce(d.currency_type, dc.currency_type)
        else d.currency_type
    end as currency_type,
    d.description
from deduped d
left join dim_companies dc
    on d.ticker = dc.ticker
left join canonical_units cu
    on d.metric_key = cu.metric_key
