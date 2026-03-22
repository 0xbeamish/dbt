{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik"],
        database="SILVER",
        snowflake_warehouse="EQUITIES_L",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

{#
    Silver dedup layer: SEC EDGAR XBRL Facts

    Cross-filing dedup to produce one authoritative value per business fact.
    Latest filing wins (handles restatements: 10-K/A supersedes 10-K).
    No filtering — all facts preserved for downstream use.
    Derivation models (YTD, Q4) filter to what they need.

    Stability flag: is_unstable is TRUE when the latest value for this fact
    differs from the previous filing's value. Derivation models use this to
    gate whether inputs are coherent before computing derived values.
    Stable by default — only flagged when positive evidence of change exists.

    Grain: one row per (cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end)
    Source: ref('silver_facts_base')
#}

with base as (
    select *
    from {{ ref('silver_facts_base') }}
    {% if is_incremental() %}
    where ingested_at > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
        from {{ this }}
    )
    {% endif %}
),

{% if is_incremental() %}
{# -- Identify groups with new data in the incremental window -- #}
triggered_groups as (
    select distinct cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end
    from base
),

{# -- Unbounded fetch: ALL filings for triggered groups.
     The previous filing may be months old — outside the 3-day window. -- #}
components as (
    select b.*
    from {{ ref('silver_facts_base') }} b
    inner join triggered_groups g
        on b.cik = g.cik
        and b.concept = g.concept
        and b.fiscal_year = g.fiscal_year
        and b.fiscal_period = g.fiscal_period
        and b.currency = g.currency
        and b.dimension_key = g.dimension_key
        and b.fiscal_year_end = g.fiscal_year_end
),
{% else %}
components as (
    select *
    from {{ ref('silver_facts_base') }}
),
{% endif %}

{# -- Collapse role_uri fan-out: one row per (group key, filing).
     silver_facts_base has grain (accession_number, concept, context_ref, role_uri).
     Multiple role_uri rows for the same fact in the same filing must be collapsed
     before the cross-filing stability comparison. -- #}
collapsed as (
    select *
    from components
    qualify row_number() over (
        partition by cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end, accession_number
        order by presentation_order asc nulls last
    ) = 1
),

{# -- Cross-filing stability: compare latest value to previous filing's value.
     filing_count distinguishes "no previous filing" from "previous had NULL value". -- #}
with_stability as (
    select
        *,
        lead(numeric_value) over (
            partition by cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end
            order by filing_date desc, accession_number desc
        ) as previous_value,
        row_number() over (
            partition by cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end
            order by filing_date desc, accession_number desc
        ) as recency_rank,
        count(*) over (
            partition by cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end
        ) as filing_count
    from collapsed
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
            || coalesce(fiscal_year_end, '')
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

        dimensions,
        dimension_key,
        derivation_class,
        html_anchor_id,
        source_line,
        source_file,
        ingested_at,

        {# -- Stability flag: stable by default, unstable only when two filings disagree
             by more than 15%. Small differences (rounding, minor corrections) are tolerated
             since they don't produce meaningfully wrong derivations. -- #}
        case
            when filing_count = 1 then false
            when equal_null(numeric_value, previous_value) then false
            when numeric_value is null or previous_value is null then true
            when previous_value = 0 then true
            when abs(numeric_value - previous_value) / abs(previous_value) <= 0.15 then false
            else true
        end as is_unstable,

        'reported' as source

    from with_stability
    where recency_rank = 1
)

select * from final
