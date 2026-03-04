{{
    config(
        materialized="view",
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

/*
    GOLD layer: SEC EDGAR Financial Metrics

    Pure projection view over Silver layer that maps columns to the schema
    contract expected by fact_equities_financial_metrics.

    CI→IS fallback: ~17 companies file combined IS/CI statements classified
    only as comprehensive_income_statement, leaving them with no income_statement
    data. This view promotes CI→IS for those company-periods so downstream
    metric extraction works. unique_id is recomputed with the post-promotion
    statement_type to maintain hash integrity.

    Source: silver_sec_xbrl_filings
*/

with has_is as (
    select distinct cik, fiscal_year, fiscal_period
    from {{ ref('silver_sec_xbrl_filings') }}
    where statement_type = 'IS'
),

silver as (
    select * from {{ ref('silver_sec_xbrl_filings') }}
),

promoted as (
    select
        -- Identifiers
        s.accession_number as filing_id,
        s.cik,

        -- Time dimensions
        s.fiscal_year,
        s.fiscal_period,
        s.period_start_date,
        s.period_end_date,
        s.report_date,

        -- The Metric
        s.concept as capiq_data_item_id,
        s.label as metric_name,
        s.terse_label as metric_description,

        -- The Value
        s.value,
        s.currency,

        -- Classification (CI→IS promotion)
        case
            when s.statement_type = 'CI' and i.cik is null
            then 'IS'
            else s.statement_type
        end as statement_type,
        s.statement_type as original_statement_type,
        s.statement_description as section_name,
        regexp_replace(
            regexp_replace(
                split_part(s.parent_concept, ':', -1),
                'Abstract$', ''
            ),
            '([a-z])([A-Z])', '\\1 \\2'
        ) as section_header,
        s.presentation_order,

        -- Attributes
        s.is_gaap,
        s.is_amendment,

        -- Additional context
        s.form_type,

        -- Source traceability (NULL for derived metrics)
        s.primary_document_url,
        s.xbrl_instance_url,
        s.html_anchor_id,
        s.source_line,

        -- Metadata
        s.source_system,
        s.ingested_at,
        s.ingested_at as updated_at

    from silver s
    left join has_is i
        on s.cik = i.cik
        and s.fiscal_year = i.fiscal_year
        and s.fiscal_period = i.fiscal_period
)

select
    {# -- Recompute unique_id with post-promotion statement_type -- #}
    md5(
        'edgar' || '|' || cast(cik as varchar) || '|'
        || capiq_data_item_id || '|' || cast(fiscal_year as varchar) || '|'
        || fiscal_period || '|' || statement_type || '|'
        || currency
    ) as unique_id,
    filing_id,
    cik,
    fiscal_year,
    fiscal_period,
    period_start_date,
    period_end_date,
    report_date,
    capiq_data_item_id,
    metric_name,
    metric_description,
    value,
    currency,
    statement_type,
    section_name,
    section_header,
    presentation_order,
    is_gaap,
    is_amendment,
    form_type,
    primary_document_url,
    xbrl_instance_url,
    html_anchor_id,
    source_line,
    source_system,
    ingested_at,
    updated_at
from promoted
{# -- When CI is promoted to IS, prefer genuine IS rows over promoted ones
     for the same (cik, concept, fiscal_year, fiscal_period) -- #}
qualify row_number() over (
    partition by cik, capiq_data_item_id, fiscal_year, fiscal_period, statement_type, currency
    order by
        case when original_statement_type = statement_type then 0 else 1 end,
        ingested_at desc
) = 1
