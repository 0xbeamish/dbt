{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_L",
        schema="EQUITIES",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

/*
    Post-temporal gap fill for internal financial metrics.

    Unions fact_equities_internal_financial_metrics with externally sourced
    fill results (CapIQ, web search) that cover data gaps. Fill results
    take priority over existing data when both exist for the same
    (ticker, fiscal_year, fiscal_period, artemis_metric).

    For fill result rows:
    - period_start_date / period_end_date: interpolated from existing data
      for the same (ticker, fiscal_year, fiscal_period)
    - unit: interpolated from the same (ticker, artemis_metric) across periods
    - source_system: cleaned from source column; priority websearch > capiq > sec_edgar > ir_extract
    - ingested_at: derived from _dlt_load_id (unix epoch)
    - unique_id, accession_number, filing_date, report_date, concept, label: null

    Source: ref('fact_equities_internal_financial_metrics_standardized')
          + source('DLT_FILL_RESULTS', 'EQUITIES_FINANCIAL_DATA_FILL_RESULTS')
*/

with existing as (
    select * from {{ ref('fact_equities_internal_financial_metrics_standardized') }}
),

dim_companies as (
    select ticker, cik, company_name
    from {{ ref('dim_equity_companies') }}
    where price_only is null
),

{# ── Fill results from latest DLT load per ticker ── #}
fill_raw as (
    select *
    from {{ source('DLT_FILL_RESULTS', 'EQUITIES_FINANCIAL_DATA_FILL_RESULTS') }}
    where found_value <> 'NULL'
      and try_cast(found_value as number(38, 10)) is not null
    qualify _dlt_load_id = max(_dlt_load_id) over (partition by ticker)
),

{# ── Clean source values and assign priority ── #}
fill_cleaned as (
    select
        ticker,
        company_name,
        try_cast(fiscal_year as integer) as fiscal_year,
        fiscal_period,
        artemis_metric,
        try_cast(found_value as number(38, 10)) as value,
        case
            when source ilike 'websearch%' then 'websearch'
            when source ilike 'capiq%' or source = 'cap' then 'capiq'
            when source ilike 'sec_edgar%' then 'sec_edgar'
            when source ilike 'ir_extract%' then 'ir_extract'
        end as source_system,
        case
            when source ilike 'websearch%' then 1
            when source ilike 'capiq%' or source = 'cap' then 2
            when source ilike 'sec_edgar%' then 3
            when source ilike 'ir_extract%' then 4
            else 5
        end as _source_priority,
        to_timestamp_tz(split_part(_dlt_load_id, '.', 1)::integer) as ingested_at
    from fill_raw
    where source ilike 'websearch%'
       or source ilike 'capiq%'
       or source = 'cap'
       or source ilike 'sec_edgar%'
       or source ilike 'ir_extract%'
),

{# ── Dedup fill results: one row per (ticker, fy, fp, metric), best source wins ── #}
fill_deduped as (
    select *
    from fill_cleaned
    qualify row_number() over (
        partition by ticker, fiscal_year, fiscal_period, artemis_metric
        order by _source_priority, abs(value) desc
    ) = 1
),

{# ── Interpolate period dates from existing data ── #}
period_date_counts as (
    select
        ticker,
        fiscal_year,
        fiscal_period,
        period_start_date,
        period_end_date,
        count(*) as date_cnt
    from existing
    where period_start_date is not null
      and period_end_date is not null
    group by ticker, fiscal_year, fiscal_period, period_start_date, period_end_date
),

period_dates as (
    select ticker, fiscal_year, fiscal_period, period_start_date, period_end_date
    from period_date_counts
    qualify row_number() over (
        partition by ticker, fiscal_year, fiscal_period
        order by date_cnt desc
    ) = 1
),

{# ── Interpolate units from existing data for same (ticker, artemis_metric) ── #}
metric_unit_counts as (
    select
        ticker,
        artemis_metric,
        unit,
        count(*) as unit_cnt
    from existing
    where unit is not null
      and artemis_metric is not null
    group by ticker, artemis_metric, unit
),

metric_units as (
    select ticker, artemis_metric, unit
    from metric_unit_counts
    qualify row_number() over (
        partition by ticker, artemis_metric
        order by unit_cnt desc
    ) = 1
),

{# ── Build fill result rows matching existing schema ── #}
fill_formatted as (
    select
        md5(f.ticker || '|' || f.fiscal_year || '|' || f.fiscal_period || '|' || f.artemis_metric || '|' || f.source_system) as unique_id,
        null::varchar                           as accession_number,
        lpad(cast(dc.cik as varchar), 10, '0')   as cik,
        f.ticker,
        coalesce(dc.company_name, f.company_name) as company_name,
        f.fiscal_year,
        f.fiscal_period,
        pd.period_start_date,
        pd.period_end_date,
        null::date                              as filing_date,
        null::date                              as report_date,
        null::varchar                           as concept,
        null::varchar                           as concept_dimension,
        f.artemis_metric,
        f.value,
        mu.unit,
        null::varchar                           as statement_type,
        null::varchar                           as statement_description,
        null::number                            as presentation_order,
        null::varchar                           as parent_concept,
        null::varchar                           as balance,
        null::boolean                           as is_gaap,
        null::boolean                           as is_derived,
        null::boolean                           as is_amendment,
        null::varchar                           as form_type,
        null::varchar                           as primary_document_url,
        null::varchar                           as xbrl_instance_url,
        null::varchar                           as html_anchor_id,
        null::number                            as source_line,
        null::varchar                           as source_section,
        null::varchar                           as source_document,
        f.source_system,
        f.ingested_at,
        null::variant                           as xbrl_concept_dimensions
    from fill_deduped f
    left join dim_companies dc
        on f.ticker = dc.ticker
    left join period_dates pd
        on f.ticker = pd.ticker
        and f.fiscal_year = pd.fiscal_year
        and f.fiscal_period = pd.fiscal_period
    left join metric_units mu
        on f.ticker = mu.ticker
        and f.artemis_metric = mu.artemis_metric
),

{# ── Union existing + fill results, dedup with fill taking priority ── #}
combined as (
    select *, 0 as _is_fill from existing
    union all
    select *, 1 as _is_fill from fill_formatted
)

select
    unique_id,
    accession_number,
    cik,
    ticker,
    company_name,
    fiscal_year,
    fiscal_period,
    period_start_date,
    period_end_date,
    filing_date,
    report_date,
    concept,
    concept_dimension,
    artemis_metric,
    value,
    unit,
    statement_type,
    statement_description,
    presentation_order,
    parent_concept,
    balance,
    is_gaap,
    is_derived,
    is_amendment,
    form_type,
    primary_document_url,
    xbrl_instance_url,
    html_anchor_id,
    source_line,
    source_section,
    source_document,
    source_system,
    ingested_at,
    xbrl_concept_dimensions
from combined
qualify row_number() over (
    partition by ticker,
                 artemis_metric,
                 fiscal_year,
                 fiscal_period
    order by _is_fill desc, ingested_at desc
) = 1
