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
    Silver base layer: SEC EDGAR XBRL Facts

    Enriches stg_facts with presentation context, fiscal period classification,
    currency extraction, derivation_class, and dimension_key. All facts preserved
    — no filters. Downstream derivation models (YTD, Q4) filter and operate on this base.

    Carries preferred_label_role and statement_type from stg_presentation to
    support downstream display_value sign convention logic.

    Grain: one row per (accession_number, concept, context_ref, role_uri)
    Dedup: within-filing only — collapses presentation parent fan-out to lowest
           presentation_order. Cross-filing dedup (restatements) handled downstream.

    Key corrections:
      - period_end_date: XBRL exclusive end date adjusted to inclusive (-1 day) for duration periods
      - fiscal_ref_date: instant periods with day=1 adjusted back one day

    Sources: ref('stg_facts'), ref('stg_presentation'),
             source('EDGAR_SEEDS', 'EDGAR_SEED_CONCEPT_ALIASES')
#}

with stg_facts as (
    select *
    from {{ ref('stg_facts') }}
    {% if is_incremental() %}
    where ingested_at > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
        from {{ this }}
    )
    {% endif %}
),

stg_presentation as (
    select *
    from {{ ref('stg_presentation') }}
    {% if is_incremental() %}
    where accession_number in (select distinct accession_number from stg_facts)
    {% endif %}
),

{# -- Concept aliases: maps orphan concepts to reference tree concepts.
     This is a static seed — changes to the seed table require --full-refresh
     to backfill existing facts. Incremental runs only process new ingestions. -- #}
concept_aliases as (
    select cik, orphan_concept, reference_concept
    from {{ source('EDGAR_SEEDS', 'EDGAR_SEED_CONCEPT_ALIASES') }}
),

{# -- Join facts to presentation context.
     Left join so facts without any presentation match are preserved.
     A fact may appear in multiple roles (e.g., Revenue on IS + a disclosure),
     producing one row per role_uri. -- #}
with_presentation as (
    select
        f.accession_number,
        f.cik,
        f.ticker,
        f.company_name,
        f.form_type,
        f.filing_date,
        f.report_date,
        f.fiscal_year_end,
        f.primary_document_url,
        f.concept,
        f.concept_name,
        f.label,
        f.terse_label,
        f.value,
        f.unit_ref,
        f.decimals,
        f.is_numeric,
        f.is_nil,
        f.period_type,
        f.period_start_date,
        {# -- XBRL endDate is exclusive. Subtract one day for duration periods
             to get the inclusive reporting end date. Instant periods are not adjusted. -- #}
        case
            when f.period_type = 'duration'
            then dateadd('day', -1, f.period_end_date)
            else f.period_end_date
        end as period_end_date,
        f.period_instant,
        f.dimensions,
        f.context_ref,
        f.html_anchor_id,
        f.source_line,
        f.source_file,
        f.ingested_at,

        p.role_uri,
        p.parent_concept,
        p.presentation_order,
        p.category,
        p.statement_description,
        p.preferred_label_role,
        p.statement_type,

        coalesce(a.reference_concept, f.concept) as reference_tree_concept

    from stg_facts f
    left join stg_presentation p
        on f.accession_number = p.accession_number
        and f.concept = p.child_concept
    left join concept_aliases a
        on f.cik = a.cik
        and f.concept = a.orphan_concept
),

{# -- Fiscal period classification.
     Derives fiscal_year, fiscal_quarter_number, fiscal_period from
     period dates + fiscal_year_end. Duration periods use the corrected
     period_end_date; instant periods use period_instant. -- #}
with_fiscal as (
    select
        *,

        try_cast(left(fiscal_year_end, 2) as integer) as fy_end_month,

        {# -- Duration in months for period classification (fuzzy ranges) -- #}
        case
            when period_type = 'duration'
            then datediff('month', period_start_date, period_end_date)
            else null
        end as period_months,

        {# -- Reference date for fiscal year assignment.
              Duration: midpoint avoids exclusive-date and 52/53-week bleed.
              Instant: day-1 adjustment if period_instant falls on 1st of month. -- #}
        case
            when period_type = 'duration'
            then dateadd('day',
                datediff('day', period_start_date, period_end_date) / 2,
                period_start_date)
            when day(period_instant) = 1
            then dateadd('day', -1, period_instant)
            else period_instant
        end as fiscal_ref_date,

        {# -- Reference month for fiscal quarter assignment.
              Duration: month of midpoint (duplicated from fiscal_ref_date because
              Snowflake cannot reference a sibling alias in the same SELECT).
              Instant: day<=5 snaps to previous month for 52/53-week calendars. -- #}
        case
            when period_type = 'duration'
            then month(dateadd('day',
                datediff('day', period_start_date, period_end_date) / 2,
                period_start_date))
            when day(period_instant) <= 5
            then month(dateadd('day', -day(period_instant), period_instant))
            else month(period_instant)
        end as quarter_ref_month

    from with_presentation
),

with_periods as (
    select
        *,

        {# -- Period class from duration months or instant date vs fiscal calendar.
              Duration: classified by month span (form-type-agnostic).
              Instant: classified by whether the date falls on a fiscal year-end
              boundary. This is form-type-agnostic — a Dec 31 balance sheet is FY
              whether it appears in a 10-K, 10-Q comparative, or S-1.
              NULL fallback: if fy_end_month is NULL (no DEI or metadata FYE),
              fall back to form_type heuristic to avoid misclassifying all instants as Q.
              The point_in_time Q4 derivation copies FY → Q4 downstream. -- #}
        case
            when period_type = 'duration' then
                case
                    when period_months between 11 and 13 then 'FY'
                    when period_months between 2 and 4 then 'Q'
                    when period_months between 5 and 7 then 'YTD_Q2'
                    when period_months between 8 and 10 then 'YTD_Q3'
                    else 'OTHER'
                end
            when period_type = 'instant' then
                case
                    when quarter_ref_month = fy_end_month then 'FY'
                    when fy_end_month is null
                        and form_type in ('10-K', '10-K/A', '20-F', '20-F/A', '40-F', '40-F/A') then 'FY'
                    else 'Q'
                end
            else 'OTHER'
        end as period_class,

        {# -- Fiscal year: if ref date month is past FY-end month, belongs to next FY -- #}
        case
            when fy_end_month is null then year(fiscal_ref_date)
            when month(fiscal_ref_date) <= fy_end_month then year(fiscal_ref_date)
            else year(fiscal_ref_date) + 1
        end as fiscal_year,

        {# -- Fiscal quarter number within fiscal year -- #}
        case
            when fy_end_month is null then ceil(quarter_ref_month / 3.0)
            else floor(
                mod(quarter_ref_month - fy_end_month - 1 + 12, 12) / 3
            ) + 1
        end as fiscal_quarter_number

    from with_fiscal
),

classified as (
    select
        *,

        {# -- Full fiscal period string -- #}
        case
            when period_class = 'FY' then 'FY'
            when period_class = 'Q' then 'Q' || cast(fiscal_quarter_number as varchar)
            when period_class in ('YTD_Q2', 'YTD_Q3') then period_class
            else 'OTHER'
        end as fiscal_period,

        {# -- Currency from unit_ref -- #}
        case
            when unit_ref ilike '%usd%' then 'USD'
            when unit_ref ilike '%eur%' then 'EUR'
            when unit_ref ilike '%gbp%' then 'GBP'
            when unit_ref ilike '%jpy%' then 'JPY'
            when unit_ref ilike '%cny%' or unit_ref ilike '%cnh%' then 'CNY'
            else upper(replace(replace(unit_ref, 'iso4217:', ''), 'ISO4217:', ''))
        end as currency,

        {# -- Numeric value for downstream math -- #}
        try_cast(value as float) as numeric_value,

        {# -- Derivation class: which Q4/YTD strategy applies.
              Evaluated in priority order — first match wins. -- #}
        case
            when period_type = 'instant'
            then 'point_in_time'
            when concept_name ilike '%WeightedAverageNumber%Share%'
                or concept_name ilike '%WeightedAverageShares%'
            then 'waso'
            when concept_name in (
                'EarningsPerShareBasic',
                'EarningsPerShareDiluted',
                'BasicEarningsLossPerShare',
                'DilutedEarningsLossPerShare'
            )
            then 'eps'
            when period_type = 'duration'
                and unit_ref not ilike '%pure%'
            then 'flow'
            else null
        end as derivation_class,

        {# -- Dimension key: stable hash of dimensional attributes for cross-filing matching.
              Computed here so downstream models (dedup, stability, derivation) can use it. -- #}
        case
            when dimensions is null or array_size(dimensions) = 0
            then 'undimensioned'
            else md5(array_to_string(array_sort(
                transform(dimensions, d -> d:axis::string || '=' || d:member::string)
            ), '|'))
        end as dimension_key

    from with_periods
),

final as (
    select
        md5(
            coalesce(accession_number, '') || '|'
            || coalesce(concept, '') || '|'
            || coalesce(context_ref, '') || '|'
            || coalesce(role_uri, '')
        ) as unique_id,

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
        context_ref,
        label,
        terse_label,
        value,
        numeric_value,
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

        role_uri,
        parent_concept,
        presentation_order,
        category,
        statement_description,
        preferred_label_role,
        statement_type,

        dimensions,
        dimension_key,
        derivation_class,
        html_anchor_id,
        source_line,
        source_file,
        ingested_at

    from classified
    qualify row_number() over (
        partition by accession_number, concept, context_ref, role_uri
        order by ingested_at desc, presentation_order asc nulls last
    ) = 1
)

select * from final
