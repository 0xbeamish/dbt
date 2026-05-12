{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities_weekly", "ai_agent_enabled"],
        group="nextgen_equities_weekly",
        snowflake_warehouse='EQUITIES_XS'
    )
}}

/*
    Consolidated internal financial-metric value overrides.

    Unions two sources:
      1. seed:  internal_financial_metrics_override_seed (hand-curated, priority 1)
      2. agent: DLT_LANDING.EQUITIES_FINANCIAL_DATA_QA_CORRECTIONS.BG_AGENT_PENDING_CORRECTIONS rows where
                verdict='corrected' (admin-approved, priority 2)

    Seed wins ties; among agent rows, the most recently decided correction wins.

    Grain: one row per (ticker, fiscal_year, fiscal_period, artemis_metric).

    Consumed by fact_equities_internal_financial_metrics — apply this override
    before downstream serving.
*/

with seed as (
    select
        ticker,
        fiscal_year,
        fiscal_period,
        artemis_metric,
        cast(value as number(38, 10)) as value,
        unit,
        'seed' as override_source,
        1 as source_priority,
        null::varchar      as correction_id,
        null::varchar      as approved_by,
        null::timestamp_tz as approved_at
    from {{ ref('internal_financial_metrics_override_seed') }}
    where ticker is not null
      and fiscal_year is not null
      and fiscal_period is not null
      and artemis_metric is not null
      and value is not null
    {# Seed has no timestamp; if the CSV has dup keys, pick deterministically by stable hash. #}
    qualify row_number() over (
        partition by ticker, fiscal_year, fiscal_period, artemis_metric
        order by md5(coalesce(cast(value as varchar), '') || coalesce(unit, ''))
    ) = 1
),

agent_approved as (
    select
        ticker,
        fiscal_year,
        fiscal_period,
        artemis_metric,
        cast(proposed_value as number(38, 10)) as value,
        unit,
        'qa_agent'        as override_source,
        2                 as source_priority,
        correction_id,
        decided_by        as approved_by,
        decided_at        as approved_at
    from {{ source('DLT_QA_CORRECTIONS', 'BG_AGENT_PENDING_CORRECTIONS') }}
    where verdict = 'corrected'
      and proposed_value is not null
      and ticker is not null
      and fiscal_year is not null
      and fiscal_period is not null
      and artemis_metric is not null
    {# If a metric was approved more than once across runs, keep the latest. #}
    qualify row_number() over (
        partition by ticker, fiscal_year, fiscal_period, artemis_metric
        order by decided_at desc nulls last
    ) = 1
),

all_overrides as (
    select * from seed
    union all
    select * from agent_approved
),

{# Seed wins (priority 1) when both sources have a row. Among same-source
   rows, latest approved_at wins. #}
deduped as (
    select *
    from all_overrides
    qualify row_number() over (
        partition by ticker, fiscal_year, fiscal_period, artemis_metric
        order by source_priority asc,
                 approved_at desc nulls last
    ) = 1
)

select
    md5(
        coalesce(ticker, '')
        || '|' || coalesce(cast(fiscal_year as varchar), '')
        || '|' || coalesce(fiscal_period, '')
        || '|' || coalesce(artemis_metric, '')
    ) as override_id,
    ticker,
    fiscal_year,
    fiscal_period,
    artemis_metric,
    value,
    unit,
    override_source,
    correction_id,
    approved_by,
    approved_at
from deduped
