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
    GOLD layer: SEC EDGAR Dimensional Financial Metrics

    Projection view over silver with frontend-friendly column renames.
    dimension_hash groups rows sharing the same multi-dimension context.
    Join to gold_sec_xbrl_hypercube_structure via dimension_axis for
    role/axis/member context.

    Source: silver_sec_xbrl_dimensional_facts
*/

with silver as (
    select * from {{ ref('silver_sec_xbrl_dimensional_facts') }}
)

select
    unique_id,
    accession_number as filing_id,
    cik,
    ticker,
    company_name,

    {# Time dimensions #}
    fiscal_year,
    fiscal_period,
    period_start_date,
    period_end_date,
    filing_date,
    report_date,

    {# The metric #}
    concept as metric_id,
    label as metric_name,
    terse_label as metric_description,

    {# The value #}
    value,
    currency,

    {# Dimension columns #}
    dimension_axis,
    dimension_axis_name,
    dimension_member,
    dimension_member_name,
    dimension_member_label,
    dimension_type,
    typed_member_value,
    dimension_count,
    dimension_hash,

    {# Attributes #}
    is_gaap,
    balance,
    is_amendment,
    form_type,

    {# Source traceability #}
    primary_document_url,
    xbrl_instance_url,
    html_anchor_id,
    source_file,
    source_line,

    {# Metadata #}
    source_system,
    ingested_at,
    ingested_at as updated_at

from silver
{# Safety net dedup — matches silver grain including typed dimensions #}
qualify row_number() over (
    partition by cik, metric_id, fiscal_year, fiscal_period,
                 dimension_axis,
                 coalesce(dimension_member, typed_member_value, ''),
                 currency
    order by ingested_at desc
) = 1
