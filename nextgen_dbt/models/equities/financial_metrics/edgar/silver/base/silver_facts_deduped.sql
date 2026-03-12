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

    Grain: one row per (cik, concept, fiscal_year, fiscal_period, currency, dimension_key)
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

with_dimension_key as (
    select
        *,
        case
            when dimensions is null or array_size(dimensions) = 0
            then 'undimensioned'
            else md5(array_to_string(array_sort(
                transform(dimensions, d -> d:axis::string || '=' || d:member::string)
            ), '|'))
        end as dimension_key
    from base
),

final as (
    select
        md5(
            coalesce(cast(cik as varchar), '') || '|'
            || coalesce(concept, '') || '|'
            || coalesce(cast(fiscal_year as varchar), '') || '|'
            || coalesce(fiscal_period, '') || '|'
            || coalesce(currency, '') || '|'
            || coalesce(dimension_key, '')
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

        'reported' as source

    from with_dimension_key
    qualify row_number() over (
        partition by cik, concept, fiscal_year, fiscal_period, currency, dimension_key
        order by filing_date desc, accession_number desc
    ) = 1
)

select * from final
