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

{%- set lookback_days = get_lookback_days() -%}

{#
    Silver base layer: SEC EDGAR XBRL Facts

    Enriches stg_facts with presentation context, fiscal period classification,
    currency extraction, derivation_class, and dimension_key. Facts are INNER JOINed
    to dim_fiscal_periods — exotic durations (1mo, 14mo) and facts from companies
    without dim coverage are dropped. Downstream derivation models (YTD, Q4) filter
    and operate on this base.

    DURABILITY CAVEAT (incremental runs): the 3-day lookback on stg_facts.ingested_at
    combined with the INNER JOIN to dim_fiscal_periods means facts whose CIK has no
    dim coverage at ingest time are permanently dropped — they fall outside the
    lookback window on subsequent runs and will not be retried. This can happen for
    new filers or when DEI extraction for a filing is delayed relative to fact
    extraction. Recovery requires --full-refresh. If dim_fiscal_periods is rebuilt
    or a CIK's regime coverage is corrected, run with --full-refresh to backfill
    previously-dropped facts.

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
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '{{ lookback_days }} days'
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
        f.fiscal_year_end as stg_fiscal_year_end,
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
        {# -- Adjust day-1 instants back to previous month for fiscal matching.
             E.g., 2024-01-01 → 2023-12-31 so it lands in the correct fiscal period. -- #}
        case
            when f.period_type = 'instant' and day(f.period_instant) = 1
            then dateadd('day', -1, f.period_instant)
            else f.period_instant
        end as fiscal_ref_date,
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

dim as (
    select
        cik,
        period_start_date,
        period_end_date,
        fiscal_year,
        fiscal_period,
        fiscal_quarter_number,
        fiscal_year_end,
        period_months
    from {{ ref('dim_fiscal_periods') }}
),

{# -- Duration facts: join to dim on (cik, start year+month, end year+month).
     The corrected period_end_date (XBRL exclusive → inclusive) is used.
     Within a single FYE regime, start+end month uniquely identifies a period
     (FY, Q1-Q4, YTD_Q2, YTD_Q3 all have distinct spans). Across regimes,
     however, the same calendar months can map to different (fiscal_year,
     fiscal_period) labels — dim_fiscal_periods keeps one row per regime
     during FYE transitions. QUALIFY disambiguates by preferring the dim
     row whose fiscal_year_end matches the filing's declared fiscal_year_end
     (stg_fiscal_year_end), falling back to the most recent regime.
     Facts with exotic durations (1mo, 14mo) that don't match any dim
     period are dropped — they don't appear on financial statements. -- #}
duration_with_fiscal as (
    select
        wp.*,
        d.fiscal_year      as dim_fiscal_year,
        d.fiscal_period     as dim_fiscal_period,
        d.fiscal_quarter_number as dim_fiscal_quarter_number,
        d.fiscal_year_end   as dim_fiscal_year_end,
        d.period_months     as dim_period_months
    from with_presentation wp
    inner join dim d
        on wp.cik = d.cik
        and year(wp.period_start_date) = year(d.period_start_date)
        and month(wp.period_start_date) = month(d.period_start_date)
        and year(wp.period_end_date) = year(d.period_end_date)
        and month(wp.period_end_date) = month(d.period_end_date)
    where wp.period_type = 'duration'
    qualify row_number() over (
        partition by wp.accession_number, wp.concept, wp.context_ref, wp.role_uri
        order by case when d.fiscal_year_end = wp.stg_fiscal_year_end then 0 else 1 end,
                 d.fiscal_year desc
    ) = 1
),

{# -- Instant facts: join to dim on (cik, year+month of adjusted instant date).
     fiscal_ref_date adjusts day-1 instants back to previous month.
     Exclude YTD periods (instants are never YTD).
     Prefer FY over Q4 when both match (same end date) — Q4 for
     point_in_time is derived downstream by silver_derived_q4. -- #}
instant_with_fiscal as (
    select
        wp.*,
        d.fiscal_year      as dim_fiscal_year,
        d.fiscal_period     as dim_fiscal_period,
        d.fiscal_quarter_number as dim_fiscal_quarter_number,
        d.fiscal_year_end   as dim_fiscal_year_end,
        d.period_months     as dim_period_months
    from with_presentation wp
    inner join dim d
        on wp.cik = d.cik
        and year(wp.fiscal_ref_date) = year(d.period_end_date)
        and month(wp.fiscal_ref_date) = month(d.period_end_date)
    where wp.period_type = 'instant'
      and d.fiscal_period not like 'YTD%'
    qualify row_number() over (
        partition by wp.accession_number, wp.concept, wp.context_ref, wp.role_uri
        order by case when d.fiscal_period = 'FY' then 0 else 1 end,
                 case when d.fiscal_year_end = wp.stg_fiscal_year_end then 0 else 1 end,
                 d.fiscal_year desc
    ) = 1
),

{# -- Union duration and instant facts with fiscal classification from dim -- #}
with_fiscal as (
    select * from duration_with_fiscal
    union all
    select * from instant_with_fiscal
),

classified as (
    select
        *,

        {# -- Fiscal fields from dim -- #}
        dim_fiscal_year as fiscal_year,
        dim_fiscal_quarter_number as fiscal_quarter_number,
        dim_fiscal_period as fiscal_period,
        dim_fiscal_year_end as fiscal_year_end,
        dim_period_months as period_months,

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

        {# -- Dimension key: stable hash of dimensional attributes for cross-filing matching -- #}
        case
            when dimensions is null or array_size(dimensions) = 0
            then 'undimensioned'
            else md5(array_to_string(array_sort(
                transform(dimensions, d -> d:axis::string || '=' || d:member::string)
            ), '|'))
        end as dimension_key

    from with_fiscal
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
