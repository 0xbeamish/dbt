{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key="artemis_metric_id",
        on_schema_change="append_new_columns",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"],
        group="nextgen_equities"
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

{# ── Majority unit per metric_key: if different tickers disagree on unit,
     the most common unit wins. Seed unit (source_priority=1, ticker=null)
     is counted alongside universe rows so it anchors the majority. ── #}
unit_majority as (
    select
        metric_key,
        unit,
        count(*) as unit_cnt
    from deduped
    where unit is not null
    group by metric_key, unit
    qualify row_number() over (
        partition by metric_key
        order by unit_cnt desc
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
    coalesce(um.unit, d.unit, 'nominal') as unit,
    case
        when lower(coalesce(um.unit, d.unit)) = 'currency' and d.ticker is not null
        then coalesce(d.currency_type, dc.currency_type)
        else d.currency_type
    end as currency_type,
    d.description
from deduped d
left join dim_companies dc
    on d.ticker = dc.ticker
left join unit_majority um
    on d.metric_key = um.metric_key
