{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik"],
        database="SILVER",
        snowflake_warehouse="EQUITIES_L",
        schema="SEC_EDGAR",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

{#
    Silver dedup layer: SEC EDGAR XBRL Facts + 8-K Parsed Facts

    Cross-filing dedup to produce one authoritative value per business fact.
    XBRL filings (10-K, 10-Q) always preferred over 8-K parsed data.
    Within XBRL, latest filing wins (handles restatements: 10-K/A supersedes 10-K).
    No filtering — all facts preserved for downstream use.
    Derivation models (YTD, Q4) filter to what they need.

    Stability flag: is_unstable is TRUE when the latest value for this fact
    differs from the previous filing's value. Derivation models use this to
    gate whether inputs are coherent before computing derived values.
    Stable by default — only flagged when positive evidence of change exists.

    Grain: one row per (cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end, statement_type)
    Source: ref('silver_facts_base'), ref('stg_8k_facts')
#}

with base as (
    select *, 'reported' as source
    from {{ ref('silver_facts_base') }}
    {% if is_incremental() %}
    where ingested_at > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
        from {{ this }}
    )
    {% endif %}
),

{% if is_incremental() %}
{# -- Identify groups with new data in the incremental window (XBRL + 8K) -- #}
triggered_groups as (
    select distinct cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end, statement_type
    from base

    union

    select distinct cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end, statement_type
    from {{ ref('stg_8k_facts') }}
    where ingested_at > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
        from {{ this }}
    )
),

{# -- Unbounded fetch: ALL filings for triggered groups from BOTH sources.
     The previous filing may be months old — outside the 3-day window. -- #}
components as (
    select b.*, 'reported' as source
    from {{ ref('silver_facts_base') }} b
    inner join triggered_groups g
        on b.cik = g.cik
        and b.concept = g.concept
        and b.fiscal_year = g.fiscal_year
        and b.fiscal_period = g.fiscal_period
        and b.currency = g.currency
        and b.dimension_key = g.dimension_key
        and b.fiscal_year_end = g.fiscal_year_end
        and equal_null(b.statement_type, g.statement_type)

    union all

    select k.*
    from {{ ref('stg_8k_facts') }} k
    inner join triggered_groups g
        on k.cik = g.cik
        and k.concept = g.concept
        and k.fiscal_year = g.fiscal_year
        and k.fiscal_period = g.fiscal_period
        and k.currency = g.currency
        and k.dimension_key = g.dimension_key
        and k.fiscal_year_end = g.fiscal_year_end
        and equal_null(k.statement_type, g.statement_type)
),
{% else %}
components as (
    select *, 'reported' as source
    from {{ ref('silver_facts_base') }}

    union all

    select *
    from {{ ref('stg_8k_facts') }}
),
{% endif %}

{# -- Within-filing dedup: collapse role_uri fan-out within the same statement_type.
     A concept can appear under multiple parent nodes in the same statement
     (e.g., different abstract parents). Pick the row with lowest presentation_order
     to get deterministic preferred_label_role selection. -- #}
collapsed as (
    select *
    from components
    qualify row_number() over (
        partition by cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end, statement_type, accession_number
        order by presentation_order asc nulls last
    ) = 1
),

{# -- Cross-filing stability: compare latest value to previous filing's value.
     XBRL preferred over 8-K via recency_rank ordering (8-K sorted last).
     previous_value and filing_count partition by source as well, so an XBRL
     row's "previous" is the prior XBRL filing (not an 8-K that XBRL is
     replacing), and an 8-K row's "previous" is the prior 8-K (only
     reachable when no XBRL exists for the fact). Without this split, a
     fact with one XBRL filing + one 8-K would compare XBRL to 8-K and
     spuriously flag is_unstable when the two disagreed by >15% (common
     because 8-K is hand-keyed press release; XBRL is structured filing). -- #}
with_stability as (
    select
        *,
        lead(numeric_value) over (
            partition by cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end, statement_type,
                case when form_type = '8-K' then 1 else 0 end
            order by filing_date desc, accession_number desc
        ) as previous_value,
        row_number() over (
            partition by cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end, statement_type
            order by
                case when form_type = '8-K' then 1 else 0 end,
                filing_date desc,
                accession_number desc
        ) as recency_rank,
        count(*) over (
            partition by cik, concept, fiscal_year, fiscal_period, currency, dimension_key, fiscal_year_end, statement_type,
                case when form_type = '8-K' then 1 else 0 end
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
            || coalesce(fiscal_year_end, '') || '|'
            || coalesce(statement_type, '')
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
        case
            when preferred_label_role ilike '%negated%' and is_numeric
            then -1 * numeric_value
            else numeric_value
        end as display_value,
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
        preferred_label_role,
        statement_type,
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

        source

    from with_stability
    where recency_rank = 1
)

select * from final
