{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik"],
        database="BRONZE",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

{#
    Bronze staging layer: SEC 8-K Parsed Facts

    Reads LLM-parsed financial data from 8-K earnings press releases.
    Filters to matched rows only, type-casts, derives fiscal period fields,
    and conforms to the silver_facts_base column shape so it can union into
    silver_facts_deduped.

    Period dates are looked up from silver_facts_base (XBRL data) when available,
    with a bottom-up fiscal calendar fallback for 8K-first scenarios.

    Grain: one row per (cik, concept, fiscal_year, fiscal_period, statement_type)
    Sources: source('EDGAR_SEC_8K', 'RAW_SEC_8K_FACTS'),
             ref('silver_facts_base'),
             source('EDGAR_SEEDS', 'EDGAR_SEED_CONCEPT_ALIASES')
#}

with source_data as (
    select
        cik,
        ticker,
        concept,
        statement_type,
        period,
        display_value,
        unit_ref,
        filing_date,
        report_date,
        fiscal_year_end,
        source_label,
        accession_number,
        html_anchor_id,
        _parsed_at
    from {{ source('EDGAR_SEC_8K', 'RAW_SEC_8K_FACTS') }}
    where matched = 'True'
    {% if is_incremental() %}
      and _parsed_at > (
          select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
          from {{ this }}
      )
    {% endif %}
),

{# -- Derive fiscal period fields from the period string (e.g. '2026-Q4', '2025-FY') -- #}
with_fiscal as (
    select
        *,
        split_part(period, '-', 1)::int as fiscal_year,
        split_part(period, '-', 2) as fiscal_period,
        case split_part(period, '-', 2)
            when 'Q1' then 1
            when 'Q2' then 2
            when 'Q3' then 3
            when 'Q4' then 4
            else null
        end as fiscal_quarter_number,
        case
            when statement_type = 'balance_sheet' then 'instant'
            else 'duration'
        end as period_type,
        case
            when split_part(period, '-', 2) = 'FY' then 12
            else 3
        end as period_months,
        split_part(concept, ':', 2) as concept_name
    from source_data
),

{# -- Currency extraction from unit_ref (same logic as silver_facts_base) -- #}
with_currency as (
    select
        *,
        case
            when unit_ref ilike '%usd%' then 'USD'
            when unit_ref ilike '%eur%' then 'EUR'
            when unit_ref ilike '%gbp%' then 'GBP'
            when unit_ref ilike '%jpy%' then 'JPY'
            when unit_ref ilike '%cny%' or unit_ref ilike '%cnh%' then 'CNY'
            else upper(replace(replace(unit_ref, 'iso4217:', ''), 'ISO4217:', ''))
        end as currency,

        {# -- Derivation class (same logic as silver_facts_base) -- #}
        case
            when statement_type = 'balance_sheet'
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
            when statement_type in ('income_statement', 'cash_flow')
                and unit_ref not ilike '%pure%'
            then 'flow'
            else null
        end as derivation_class
    from with_fiscal
),

{# -- Period date lookup from XBRL data.
     Finds the most recent XBRL filing's period dates for each (cik, fiscal_year, fiscal_period).
     Falls back to fiscal calendar math if no XBRL data exists. -- #}
period_lookup as (
    select
        cik,
        fiscal_year,
        fiscal_period,
        period_start_date,
        period_end_date,
        period_instant
    from {{ ref('silver_facts_base') }}
    where period_start_date is not null
    qualify row_number() over (
        partition by cik, fiscal_year, fiscal_period
        order by filing_date desc
    ) = 1
),

{# -- Concept aliases: maps orphan concepts to reference tree concepts -- #}
concept_aliases as (
    select cik, orphan_concept, reference_concept
    from {{ source('EDGAR_SEEDS', 'EDGAR_SEED_CONCEPT_ALIASES') }}
),

{# -- Join period dates and aliases -- #}
enriched as (
    select
        s.*,
        {# -- Period dates: prefer XBRL lookup, fallback to fiscal calendar math -- #}
        {# -- Fallback quarter-end: FY start month + (quarter * 3) months.
             FY start month = (fiscal_year_end % 12) + 1.
             E.g. Dec FY (fye=12): start=Jan, Q1 end=Mar 31, Q2 end=Jun 30, etc.
             For FY/Q4, this equals the fiscal year-end date. -- #}
        coalesce(
            p.period_end_date,
            case
                when s.fiscal_quarter_number is not null
                then last_day(
                    dateadd('month', (s.fiscal_quarter_number * 3) - 1,
                        date_from_parts(s.fiscal_year, (s.fiscal_year_end::int % 12) + 1, 1)
                    )
                )
                else last_day(
                    try_to_date(s.fiscal_year::varchar || '-' || lpad(s.fiscal_year_end, 2, '0') || '-01', 'YYYY-MM-DD')
                )
            end
        ) as resolved_period_end_date,

        coalesce(
            p.period_start_date,
            case
                when s.period_type = 'duration' and s.fiscal_quarter_number is not null
                then dateadd('month', (s.fiscal_quarter_number - 1) * 3,
                    date_from_parts(s.fiscal_year, (s.fiscal_year_end::int % 12) + 1, 1)
                )
                when s.period_type = 'duration'
                then dateadd('day', 1, dateadd('month', -s.period_months,
                    last_day(
                        try_to_date(s.fiscal_year::varchar || '-' || lpad(s.fiscal_year_end, 2, '0') || '-01', 'YYYY-MM-DD')
                    )
                ))
                else null
            end
        ) as resolved_period_start_date,

        coalesce(
            p.period_instant,
            case
                when s.period_type = 'instant' and s.fiscal_quarter_number is not null
                then last_day(
                    dateadd('month', (s.fiscal_quarter_number * 3) - 1,
                        date_from_parts(s.fiscal_year, (s.fiscal_year_end::int % 12) + 1, 1)
                    )
                )
                when s.period_type = 'instant'
                then last_day(
                    try_to_date(s.fiscal_year::varchar || '-' || lpad(s.fiscal_year_end, 2, '0') || '-01', 'YYYY-MM-DD')
                )
                else null
            end
        ) as resolved_period_instant,

        coalesce(a.reference_concept, s.concept) as reference_tree_concept

    from with_currency s
    left join period_lookup p
        on s.cik = p.cik
        and s.fiscal_year = p.fiscal_year
        and s.fiscal_period = p.fiscal_period
    left join concept_aliases a
        on s.cik = a.cik
        and s.concept = a.orphan_concept
),

{# -- Final select: conform to silver_facts_base column shape + source column.
     Column order matches silver_facts_base exactly. -- #}
final as (
    select
        md5(
            coalesce(cik, '') || '|'
            || coalesce(concept, '') || '|'
            || coalesce(cast(fiscal_year as varchar), '') || '|'
            || coalesce(fiscal_period, '') || '|'
            || coalesce(currency, '') || '|'
            || 'undimensioned' || '|'
            || coalesce(fiscal_year_end, '') || '|'
            || coalesce(statement_type, '')
        ) as unique_id,

        accession_number,
        cik,
        ticker,
        null::varchar as company_name,
        '8-K' as form_type,
        filing_date::date as filing_date,
        report_date::date as report_date,
        fiscal_year_end,
        null::varchar as primary_document_url,

        concept,
        reference_tree_concept,
        concept_name,
        null::varchar as context_ref,
        source_label as label,
        null::varchar as terse_label,
        display_value as value,
        try_cast(display_value as number(38, 6)) as numeric_value,
        unit_ref,
        null::varchar as decimals,
        try_cast(display_value as number(38, 6)) is not null as is_numeric,
        false as is_nil,

        period_type,
        resolved_period_start_date as period_start_date,
        resolved_period_end_date as period_end_date,
        resolved_period_instant as period_instant,
        period_months,
        fiscal_year,
        fiscal_quarter_number,
        fiscal_period,
        currency,

        null::varchar as role_uri,
        null::varchar as parent_concept,
        null::number as presentation_order,
        null::varchar as category,
        null::varchar as statement_description,
        null::varchar as preferred_label_role,
        statement_type,

        null::variant as dimensions,
        'undimensioned' as dimension_key,
        derivation_class,
        html_anchor_id,
        null::integer as source_line,
        null::varchar as source_file,
        _parsed_at as ingested_at,

        '8k_parsed' as source

    from enriched
)

select * from final
