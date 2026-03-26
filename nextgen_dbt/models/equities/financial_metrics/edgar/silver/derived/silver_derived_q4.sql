{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik"],
        database="SILVER",
        snowflake_warehouse="EQUITIES_XS",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

{#
    Silver derivation layer: Q4 derivation from annual and quarterly data

    Derives standalone Q4 values where not directly reported. Three derivation
    classes with distinct formulas:
      - flow:          Q4 = FY - Q1 - Q2 - Q3
      - waso:          Q4 = 4*FY - Q1 - Q2 - Q3
      - point_in_time: Q4 = copy FY value (balance sheet items)

    Filters:
      - derivation_class in ('flow', 'waso', 'point_in_time')
      - currency = 'USD' (excludes counts, rates, and non-monetary units)
      - Statement category only (excludes disclosure/footnote items)
      - EPS excluded — handled in silver_derived_ratios

    Incremental strategy:
      - Trigger: 3-day window identifies groups with new data from either source
      - Components: unbounded lookup fetches all periods for triggered groups
      - Full refresh: scans all data from both sources

    Sources: ref('silver_facts_deduped'), ref('silver_derived_ytd'), ref('silver_facts_base')
#}

with deduped as (
    select *
    from {{ ref('silver_facts_deduped') }}
    where derivation_class in ('flow', 'waso', 'point_in_time')
      and (currency = 'USD' or derivation_class = 'waso')
),

ytd_derived as (
    select *
    from {{ ref('silver_derived_ytd') }}
),

{# -- Union reported + derived, prefer reported when both exist -- #}
combined as (
    select * from deduped
    union all
    select * from ytd_derived
),

preferred as (
    select *
    from combined
    qualify row_number() over (
        partition by cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end, statement_type
        order by case when accession_number not like 'DERIVED%' then 0 else 1 end
    ) = 1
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
    from preferred
    where ingested_at > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
        from {{ this }}
    )
),

{# -- Fetch ALL periods for triggered groups (unbounded lookup) -- #}
components as (
    select p.*
    from preferred p
    inner join triggered_groups g
        on p.cik = g.cik
        and p.concept = g.concept
        and p.fiscal_year = g.fiscal_year
        and p.currency = g.currency
        and p.dimension_key = g.dimension_key
        and p.fiscal_year_end = g.fiscal_year_end
        and equal_null(p.statement_type, g.statement_type)
    inner join statement_concepts sc
        on p.cik = sc.cik
        and p.concept = sc.concept
),
{% else %}
components as (
    select p.*
    from preferred p
    inner join statement_concepts sc
        on p.cik = sc.cik
        and p.concept = sc.concept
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
        max(case when fiscal_period = 'Q2' then numeric_value end) as q2_value,
        max(case when fiscal_period = 'Q2' then display_value end) as q2_display,
        max(case when fiscal_period = 'Q3' then numeric_value end) as q3_value,
        max(case when fiscal_period = 'Q3' then display_value end) as q3_display,
        max(case when fiscal_period = 'FY' then numeric_value end) as fy_value,
        max(case when fiscal_period = 'FY' then display_value end) as fy_display,

        {# -- Existence check: detect any Q4 row including xsi:nil facts (numeric_value is NULL for nil) -- #}
        max(case when fiscal_period = 'Q4' then 1 end) as q4_exists,

        {# -- Derivation class from FY row (determines formula) -- #}
        max(case when fiscal_period = 'FY' then derivation_class end) as fy_derivation_class,

        {# -- Period dates for deriving start/end -- #}
        max(case when fiscal_period = 'Q3' then period_end_date end) as q3_period_end_date,
        max(case when fiscal_period = 'FY' then period_start_date end) as fy_period_start_date,
        max(case when fiscal_period = 'FY' then period_end_date end) as fy_period_end_date,
        max(case when fiscal_period = 'FY' then period_instant end) as fy_period_instant,
        max(case when fiscal_period = 'FY' then period_type end) as fy_period_type,
        max(case when fiscal_period = 'FY' then period_months end) as fy_period_months,

        {# -- Metadata from FY row -- #}
        max(case when fiscal_period = 'FY' then ticker end) as fy_ticker,
        max(case when fiscal_period = 'FY' then company_name end) as fy_company_name,
        max(case when fiscal_period = 'FY' then fiscal_year_end end) as fy_fiscal_year_end,
        max(case when fiscal_period = 'FY' then label end) as fy_label,
        max(case when fiscal_period = 'FY' then terse_label end) as fy_terse_label,
        max(case when fiscal_period = 'FY' then unit_ref end) as fy_unit_ref,
        max(case when fiscal_period = 'FY' then decimals end) as fy_decimals,
        max(case when fiscal_period = 'FY' then dimensions end) as fy_dimensions,
        max(case when fiscal_period = 'FY' then ingested_at end) as fy_ingested_at,

        {# -- Stability flags for derivation gate -- #}
        max(case when fiscal_period = 'Q1' then case when is_unstable then 1 else 0 end end) as q1_unstable,
        max(case when fiscal_period = 'Q2' then case when is_unstable then 1 else 0 end end) as q2_unstable,
        max(case when fiscal_period = 'Q3' then case when is_unstable then 1 else 0 end end) as q3_unstable,
        max(case when fiscal_period = 'FY' then case when is_unstable then 1 else 0 end end) as fy_unstable,

        max(reference_tree_concept) as reference_tree_concept,
        max(preferred_label_role) as preferred_label_role

    from components
    where fiscal_period in ('Q1', 'Q2', 'Q3', 'Q4', 'FY')
    group by cik, concept, concept_name, fiscal_year, currency, dimension_key, fiscal_year_end, statement_type
),

{# -- Derive Q4 for flow class: FY - Q1 - Q2 - Q3 -- #}
derive_flow as (
    select *,
        fy_value - q1_value - q2_value - q3_value as derived_value,
        fy_display - q1_display - q2_display - q3_display as derived_display_value,
        'DERIVED:FY-Q1-Q2-Q3' as derived_accession_number,
        'flow' as derived_class
    from pivoted
    where fy_derivation_class = 'flow'
      and fy_value is not null
      and q1_value is not null
      and q2_value is not null
      and q3_value is not null
      and q4_exists is null
      {# -- Stability gate: block when inputs have mixed instability.
           All-unstable (=4) is allowed because if all inputs changed together,
           the new values likely reflect the same restated scope (e.g., post-spinoff),
           so the subtraction remains coherent. -- #}
      and (
          coalesce(q1_unstable, 0) + coalesce(q2_unstable, 0) + coalesce(q3_unstable, 0) + coalesce(fy_unstable, 0) = 0
          or coalesce(q1_unstable, 0) + coalesce(q2_unstable, 0) + coalesce(q3_unstable, 0) + coalesce(fy_unstable, 0) = 4
      )
),

{# -- Derive Q4 for waso class: 4*FY - Q1 - Q2 - Q3 -- #}
derive_waso as (
    select *,
        4 * fy_value - q1_value - q2_value - q3_value as derived_value,
        4 * fy_display - q1_display - q2_display - q3_display as derived_display_value,
        'DERIVED:FY-Q1-Q2-Q3' as derived_accession_number,
        'waso' as derived_class
    from pivoted
    where fy_derivation_class = 'waso'
      and fy_value is not null
      and q1_value is not null
      and q2_value is not null
      and q3_value is not null
      and q4_exists is null
      {# -- Stability gate: block when inputs have mixed instability.
           All-unstable (=4) is allowed because if all inputs changed together,
           the new values likely reflect the same restated scope (e.g., post-spinoff),
           so the subtraction remains coherent. -- #}
      and (
          coalesce(q1_unstable, 0) + coalesce(q2_unstable, 0) + coalesce(q3_unstable, 0) + coalesce(fy_unstable, 0) = 0
          or coalesce(q1_unstable, 0) + coalesce(q2_unstable, 0) + coalesce(q3_unstable, 0) + coalesce(fy_unstable, 0) = 4
      )
),

{# -- Derive Q4 for point_in_time class: copy FY value -- #}
derive_point_in_time as (
    select *,
        fy_value as derived_value,
        fy_display as derived_display_value,
        'DERIVED:FY_COPY' as derived_accession_number,
        'point_in_time' as derived_class
    from pivoted
    where fy_derivation_class = 'point_in_time'
      and fy_value is not null
      and q4_exists is null
      {# -- Stability gate: point_in_time only uses FY -- #}
      and coalesce(fy_unstable, 0) = 0
),

{# -- Union all three derivation classes -- #}
unioned as (
    select * from derive_flow
    union all
    select * from derive_waso
    union all
    select * from derive_point_in_time
),

final as (
    select
        md5(
            coalesce(cast(cik as varchar), '') || '|'
            || coalesce(concept, '') || '|'
            || coalesce(cast(fiscal_year as varchar), '') || '|'
            || 'Q4' || '|'
            || coalesce(currency, '') || '|'
            || coalesce(dimension_key, '') || '|'
            || coalesce(fy_fiscal_year_end, '') || '|'
            || coalesce(statement_type, '')
        ) as unique_id,

        derived_accession_number as accession_number,
        cik,
        fy_ticker as ticker,
        fy_company_name as company_name,
        'DERIVED_Q4' as form_type,
        null::date as filing_date,
        null::date as report_date,
        fy_fiscal_year_end as fiscal_year_end,
        null::varchar as primary_document_url,

        concept,
        reference_tree_concept,
        concept_name,
        fy_label as label,
        fy_terse_label as terse_label,
        cast(derived_value as varchar) as value,
        derived_value as numeric_value,
        derived_display_value as display_value,
        fy_unit_ref as unit_ref,
        fy_decimals as decimals,
        true as is_numeric,
        false as is_nil,

        case
            when derived_class in ('flow', 'waso') then 'duration'
            else fy_period_type
        end as period_type,
        case
            when derived_class in ('flow', 'waso') then dateadd('day', 1, q3_period_end_date)
            else fy_period_start_date
        end as period_start_date,
        case
            when derived_class in ('flow', 'waso') then fy_period_end_date
            else fy_period_end_date
        end as period_end_date,
        case
            when derived_class in ('flow', 'waso') then null::date
            else fy_period_instant
        end as period_instant,
        case
            when derived_class in ('flow', 'waso') then 3
            else fy_period_months
        end as period_months,
        fiscal_year,
        4 as fiscal_quarter_number,
        'Q4' as fiscal_period,
        currency,

        fy_dimensions as dimensions,
        dimension_key,
        derived_class as derivation_class,
        null::varchar as html_anchor_id,
        null::integer as source_line,
        null::varchar as source_file,
        preferred_label_role,
        statement_type,
        fy_ingested_at as ingested_at,

        {# -- Derived rows inherit worst-case instability from inputs.
             point_in_time: gate already filtered fy_unstable > 0, so always false here.
             flow/waso: gate ensures either all stable (=0) or all unstable (=4),
             so this flags rows where all inputs were coherently restated. -- #}
        case
            when derived_class = 'point_in_time' then false
            else (coalesce(q1_unstable, 0) + coalesce(q2_unstable, 0) + coalesce(q3_unstable, 0) + coalesce(fy_unstable, 0)) > 0
        end as is_unstable,
        'derived_q4' as source

    from unioned
)

select * from final
