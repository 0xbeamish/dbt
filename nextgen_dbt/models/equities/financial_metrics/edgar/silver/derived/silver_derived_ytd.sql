{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik"],
        database="SILVER",
        snowflake_warehouse="EQUITIES_XS",
        schema="SEC_EDGAR",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

{#
    Silver derivation layer: YTD-to-standalone quarterly conversion

    Converts YTD cumulative values to standalone quarterly values for
    flow derivation class facts. Only produces rows where the standalone
    quarter is missing from silver_facts_deduped.

    Derivations:
      - Standalone Q2 = YTD_Q2 - Q1
      - Standalone Q3 = YTD_Q3 - YTD_Q2

    Filters:
      - derivation_class = 'flow' (additive duration metrics only)
      - currency = 'USD' (excludes counts, rates, and non-monetary units)
      - Statement category only (excludes disclosure/footnote items)

    Incremental strategy:
      - Trigger: 3-day window identifies groups with new flow data
      - Components: unbounded lookup fetches all periods for triggered groups
      - Full refresh: scans all of silver_facts_deduped

    Source: ref('silver_facts_deduped'), ref('silver_facts_base')
#}

with deduped as (
    select *
    from {{ ref('silver_facts_deduped') }}
    where derivation_class = 'flow'
      and currency = 'USD'
),

{# -- Concepts that appear on a primary financial statement for each company -- #}
statement_concepts as (
    select distinct cik, concept
    from {{ ref('silver_facts_base') }}
    where category = 'Statement'
),

{% if is_incremental() %}
{# -- Identify groups that have new data in the incremental window -- #}
triggered_groups as (
    select distinct
        cik,
        concept,
        fiscal_year,
        currency,
        dimension_key,
        fiscal_year_end,
        statement_type
    from deduped
    where ingested_at > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
        from {{ this }}
    )
),

{# -- Fetch ALL periods for triggered groups (unbounded lookup) -- #}
components as (
    select d.*
    from deduped d
    inner join triggered_groups g
        on d.cik = g.cik
        and d.concept = g.concept
        and d.fiscal_year = g.fiscal_year
        and d.currency = g.currency
        and d.dimension_key = g.dimension_key
        and d.fiscal_year_end = g.fiscal_year_end
        and equal_null(d.statement_type, g.statement_type)
    inner join statement_concepts sc
        on d.cik = sc.cik
        and d.concept = sc.concept
),
{% else %}
components as (
    select d.*
    from deduped d
    inner join statement_concepts sc
        on d.cik = sc.cik
        and d.concept = sc.concept
),
{% endif %}

{# -- Pivot: one row per group with all period values as columns -- #}
pivoted as (
    select
        cik,
        concept,
        concept_name,
        fiscal_year,
        currency,
        dimension_key,
        statement_type,

        {# -- Values for derivation math -- #}
        max(case when fiscal_period = 'Q1' then numeric_value end) as q1_value,
        max(case when fiscal_period = 'Q1' then display_value end) as q1_display,
        {# -- Existence checks: detect any Q2/Q3 row including xsi:nil facts (numeric_value is NULL for nil) -- #}
        max(case when fiscal_period = 'Q2' then 1 end) as q2_exists,
        max(case when fiscal_period = 'Q3' then 1 end) as q3_exists,
        max(case when fiscal_period = 'YTD_Q2' then numeric_value end) as ytd_q2_value,
        max(case when fiscal_period = 'YTD_Q2' then display_value end) as ytd_q2_display,
        max(case when fiscal_period = 'YTD_Q3' then numeric_value end) as ytd_q3_value,
        max(case when fiscal_period = 'YTD_Q3' then display_value end) as ytd_q3_display,

        {# -- Stability flags for derivation gate -- #}
        max(case when fiscal_period = 'Q1' then case when is_unstable then 1 else 0 end end) as q1_unstable,
        max(case when fiscal_period = 'YTD_Q2' then case when is_unstable then 1 else 0 end end) as ytd_q2_unstable,
        max(case when fiscal_period = 'YTD_Q3' then case when is_unstable then 1 else 0 end end) as ytd_q3_unstable,

        {# -- Period dates for deriving start/end -- #}
        max(case when fiscal_period = 'Q1' then period_end_date end) as q1_period_end_date,
        max(case when fiscal_period = 'YTD_Q2' then period_end_date end) as ytd_q2_period_end_date,
        max(case when fiscal_period = 'YTD_Q3' then period_end_date end) as ytd_q3_period_end_date,

        {# -- Metadata from YTD rows.
             fiscal_year_end is sourced from the YTD row, not Q1. This is safe because
             the components join already filters by fiscal_year_end, ensuring Q1 and
             YTD rows share the same FYE before they reach the pivot. -- #}
        max(case when fiscal_period = 'YTD_Q2' then ticker end) as ytd_q2_ticker,
        max(case when fiscal_period = 'YTD_Q3' then ticker end) as ytd_q3_ticker,
        max(case when fiscal_period = 'YTD_Q2' then company_name end) as ytd_q2_company_name,
        max(case when fiscal_period = 'YTD_Q3' then company_name end) as ytd_q3_company_name,
        max(case when fiscal_period = 'YTD_Q2' then fiscal_year_end end) as ytd_q2_fiscal_year_end,
        max(case when fiscal_period = 'YTD_Q3' then fiscal_year_end end) as ytd_q3_fiscal_year_end,
        max(case when fiscal_period = 'YTD_Q2' then label end) as ytd_q2_label,
        max(case when fiscal_period = 'YTD_Q3' then label end) as ytd_q3_label,
        max(case when fiscal_period = 'YTD_Q2' then terse_label end) as ytd_q2_terse_label,
        max(case when fiscal_period = 'YTD_Q3' then terse_label end) as ytd_q3_terse_label,
        max(case when fiscal_period = 'YTD_Q2' then unit_ref end) as ytd_q2_unit_ref,
        max(case when fiscal_period = 'YTD_Q3' then unit_ref end) as ytd_q3_unit_ref,
        max(case when fiscal_period = 'YTD_Q2' then decimals end) as ytd_q2_decimals,
        max(case when fiscal_period = 'YTD_Q3' then decimals end) as ytd_q3_decimals,
        max(case when fiscal_period = 'YTD_Q2' then dimensions end) as ytd_q2_dimensions,
        max(case when fiscal_period = 'YTD_Q3' then dimensions end) as ytd_q3_dimensions,
        max(case when fiscal_period = 'YTD_Q2' then ingested_at end) as ytd_q2_ingested_at,
        max(case when fiscal_period = 'YTD_Q3' then ingested_at end) as ytd_q3_ingested_at,
        max(reference_tree_concept) as reference_tree_concept,
        max(preferred_label_role) as preferred_label_role

    from components
    where fiscal_period in ('Q1', 'Q2', 'Q3', 'YTD_Q2', 'YTD_Q3')
    group by cik, concept, concept_name, fiscal_year, currency, dimension_key, fiscal_year_end, statement_type
),

{# -- Derive Q2 standalone where ready and not already reported -- #}
derive_q2 as (
    select
        cik,
        concept,
        concept_name,
        fiscal_year,
        currency,
        dimension_key,
        reference_tree_concept,
        statement_type,
        preferred_label_role,
        'Q2' as fiscal_period,
        2 as fiscal_quarter_number,
        ytd_q2_value - q1_value as numeric_value,
        ytd_q2_display - q1_display as display_value,
        dateadd('day', 1, q1_period_end_date) as period_start_date,
        ytd_q2_period_end_date as period_end_date,
        'DERIVED:YTD_Q2-Q1' as accession_number,
        ytd_q2_ticker as ticker,
        ytd_q2_company_name as company_name,
        ytd_q2_fiscal_year_end as fiscal_year_end,
        ytd_q2_label as label,
        ytd_q2_terse_label as terse_label,
        ytd_q2_unit_ref as unit_ref,
        ytd_q2_decimals as decimals,
        ytd_q2_dimensions as dimensions,
        ytd_q2_ingested_at as ingested_at,
        case when coalesce(q1_unstable, 0) + coalesce(ytd_q2_unstable, 0) > 0 then true else false end as is_unstable
    from pivoted
    where q1_value is not null
      and ytd_q2_value is not null
      and q2_exists is null
      {# -- Stability gate: block when inputs have mixed instability -- #}
      and coalesce(q1_unstable, 0) + coalesce(ytd_q2_unstable, 0) in (0, 2)
),

{# -- Derive Q3 standalone where ready and not already reported -- #}
derive_q3 as (
    select
        cik,
        concept,
        concept_name,
        fiscal_year,
        currency,
        dimension_key,
        reference_tree_concept,
        statement_type,
        preferred_label_role,
        'Q3' as fiscal_period,
        3 as fiscal_quarter_number,
        ytd_q3_value - ytd_q2_value as numeric_value,
        ytd_q3_display - ytd_q2_display as display_value,
        dateadd('day', 1, ytd_q2_period_end_date) as period_start_date,
        ytd_q3_period_end_date as period_end_date,
        'DERIVED:YTD_Q3-YTD_Q2' as accession_number,
        ytd_q3_ticker as ticker,
        ytd_q3_company_name as company_name,
        ytd_q3_fiscal_year_end as fiscal_year_end,
        ytd_q3_label as label,
        ytd_q3_terse_label as terse_label,
        ytd_q3_unit_ref as unit_ref,
        ytd_q3_decimals as decimals,
        ytd_q3_dimensions as dimensions,
        ytd_q3_ingested_at as ingested_at,
        case when coalesce(ytd_q2_unstable, 0) + coalesce(ytd_q3_unstable, 0) > 0 then true else false end as is_unstable
    from pivoted
    where ytd_q2_value is not null
      and ytd_q3_value is not null
      and q3_exists is null
      {# -- Stability gate: block when inputs have mixed instability -- #}
      and coalesce(ytd_q2_unstable, 0) + coalesce(ytd_q3_unstable, 0) in (0, 2)
),

{# -- Union Q2 and Q3 derived rows -- #}
unioned as (
    select * from derive_q2
    union all
    select * from derive_q3
),

final as (
    select
        md5(
            coalesce(cast(cik as varchar), '') || '|'
            || coalesce(concept, '') || '|'
            || coalesce(cast(fiscal_year as varchar), '') || '|'
            || coalesce(fiscal_period, '') || '|'
            || coalesce(currency, '') || '|'
            || coalesce(dimension_key, '') || '|'
            || coalesce(fiscal_year_end, '') || '|'
            || coalesce(statement_type, '')
        ) as unique_id,

        accession_number,
        cik,
        ticker,
        company_name,
        'DERIVED_YTD' as form_type,
        null::date as filing_date,
        null::date as report_date,
        fiscal_year_end,
        null::varchar as primary_document_url,

        concept,
        reference_tree_concept,
        concept_name,
        label,
        terse_label,
        cast(numeric_value as varchar) as value,
        numeric_value,
        display_value,
        unit_ref,
        decimals,
        true as is_numeric,
        false as is_nil,

        'duration' as period_type,
        period_start_date,
        period_end_date,
        null::date as period_instant,
        3 as period_months,
        fiscal_year,
        fiscal_quarter_number,
        fiscal_period,
        currency,

        dimensions,
        dimension_key,
        'flow' as derivation_class,
        null::varchar as html_anchor_id,
        null::integer as source_line,
        null::varchar as source_file,
        preferred_label_role,
        statement_type,
        ingested_at,
        is_unstable,

        'derived_ytd' as source

    from unioned
)

select * from final
