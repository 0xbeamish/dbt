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
    Silver intermediate layer: reported facts + period derivations (YTD, Q4)

    Pure union of:
      - silver_facts_deduped (source='reported') — authoritative reported values
      - silver_derived_ytd (source='derived_ytd') — standalone Q2/Q3 from YTD
      - silver_derived_q4 (source='derived_q4') — Q4 from FY and quarters

    No dedup needed — derived models only produce rows where reported values
    are missing. The source column identifies the origin of each row.

    Downstream: silver_facts_final reads from this to add cross-concept
    derivations (EPS) before gold layer consumption.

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

with unioned as (
    select {{ cols }} from {{ ref('silver_facts_deduped') }}
    union all
    select {{ cols }} from {{ ref('silver_derived_ytd') }}
    union all
    select {{ cols }} from {{ ref('silver_derived_q4') }}
)

select * from unioned
qualify row_number() over (
    partition by unique_id
    order by case source
        when 'reported'    then 0
        when '8k_parsed'   then 1
        when 'derived_ytd' then 2
        when 'derived_q4'  then 3
        else 4
    end
) = 1
