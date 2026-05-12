{{
    config(
        materialized="view",
        database="SILVER",
        schema="SEC_EDGAR",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly",
        snowflake_warehouse='EQUITIES_XS'
    )
}}

{#
    Silver final layer: all facts including cross-concept derivations

    Union of:
      - silver_facts_q4_ytd (reported + YTD + Q4 period derivations)
      - silver_derived_eps (Q4 EPS from net income / shares)
      - silver_artemis_calculations (margin ratios from revenue + income)

    Single entry point for gold layer consumption.

    display_value is computed upstream in silver_facts_deduped (for reported facts)
    and derived via math on display_value in the derivation models. It arrives here
    already sign-adjusted — no computation needed at this layer.

    Grain: one row per (cik, concept, statement_type, fiscal_year, fiscal_period, currency, dimension_key)
#}

{% set cols %}
    unique_id,
    accession_number,
    cik,
    ticker,
    company_name,
    form_type,
    filing_date,
    report_date,
    fiscal_year_end,
    primary_document_url,
    concept,
    reference_tree_concept,
    concept_name,
    label,
    terse_label,
    value,
    numeric_value,
    display_value,
    unit_ref,
    decimals,
    is_numeric,
    is_nil,
    period_type,
    period_start_date,
    period_end_date,
    period_instant,
    period_months,
    fiscal_year,
    fiscal_quarter_number,
    fiscal_period,
    currency,
    dimensions,
    dimension_key,
    derivation_class,
    html_anchor_id,
    source_line,
    source_file,
    ingested_at,
    is_unstable,
    source,
    statement_type,
    preferred_label_role
{% endset %}

select {{ cols }} from {{ ref('silver_facts_q4_ytd') }}
union all
select {{ cols }} from {{ ref('silver_derived_eps') }}
union all
select {{ cols }} from {{ ref('silver_artemis_calculations') }}
union all
select {{ cols }} from {{ ref('stg_crcl_s1_manual') }}
