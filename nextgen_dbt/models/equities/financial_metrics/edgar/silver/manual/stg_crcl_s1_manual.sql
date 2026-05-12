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
    Manual S-1 data for Circle (CRCL) Q1 2024 and Q1 2025.
    Source: S-1/A filing https://www.sec.gov/Archives/edgar/data/1876042/000119312525126208/d737521ds1a.htm
    Values in seed are in thousands (as reported in S-1); multiplied by 1000 here.
#}

select
    md5(concept || '|' || fiscal_year::varchar || '|' || fiscal_period || '|undimensioned') as unique_id,
    'MANUAL:S1' as accession_number,
    '0001876042' as cik,
    'CRCL' as ticker,
    'Circle Internet Group, Inc.' as company_name,
    'S-1' as form_type,
    null::date as filing_date,
    period_end_date::date as report_date,
    '12-31' as fiscal_year_end,
    'https://www.sec.gov/Archives/edgar/data/1876042/000119312525126208/d737521ds1a.htm#fin737521_23' as primary_document_url,
    concept,
    null::varchar as reference_tree_concept,
    concept as concept_name,
    label,
    label as terse_label,
    (value_thousands * 1000)::varchar as value,
    (value_thousands * 1000)::number(38, 0) as numeric_value,
    value_thousands * 1000 as display_value,
    unit_ref,
    '-3' as decimals,
    true as is_numeric,
    false as is_nil,
    'duration' as period_type,
    period_start_date::date as period_start_date,
    period_end_date::date as period_end_date,
    null::date as period_instant,
    3 as period_months,
    fiscal_year,
    case fiscal_period
        when 'Q1' then 1
        when 'Q2' then 2
        when 'Q3' then 3
        when 'Q4' then 4
    end as fiscal_quarter_number,
    fiscal_period,
    'USD' as currency,
    null::variant as dimensions,
    'undimensioned' as dimension_key,
    'flow' as derivation_class,
    null::varchar as html_anchor_id,
    null::integer as source_line,
    null::varchar as source_file,
    current_timestamp() as ingested_at,
    false as is_unstable,
    'manual_s1' as source,
    'income_statement' as statement_type,
    null::varchar as preferred_label_role
from {{ ref('seed_crcl_s1_facts') }}
