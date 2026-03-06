{{
    config(
        materialized="incremental",
        unique_key=["fact_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "period_end_date"],
        database="BRONZE",
        snowflake_warehouse="EQUITIES_L",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

/*
    BRONZE layer: SEC EDGAR XBRL Dimensional Facts

    Flattens dimensional XBRL facts into one row per (filing, concept, context,
    dimension_axis). The dimensions VARIANT array is LATERAL FLATTENed so each
    axis/member pair gets its own row. A dimension_hash groups rows that share
    the same multi-dimension context.

    Dimensional facts only — the inverse of bronze_sec_xbrl_filings which
    handles consolidated (non-dimensional) data.

    No statement classification (IS/BS/CF) or presentation ordering — those
    concepts don't apply to dimensional breakdowns. The hypercube structure
    model provides role/axis/member context for these facts.

    Sources: DLT_LANDING.raw_sec_xbrl_filings (facts, filing_metadata, concepts)
*/

with filing_metadata as (
    select
        fm.accession_number,
        fm.cik,
        fm.ticker,
        fm.company_name,
        fm.form_type,
        try_cast(fm.filing_date as date) as filing_date,
        try_cast(fm.report_date as date) as report_date,
        fm.fiscal_year_end,
        fm.primary_document_url,
        fm.xbrl_instance_url,
        fm.extraction_timestamp
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_filing_metadata') }} fm
    where fm.form_type in (
        '10-K', '10-K/A', '20-F', '20-F/A',
        '10-Q', '10-Q/A'
    )
    {% if is_incremental() %}
        and fm.extraction_timestamp > (
            select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
            from {{ this }}
        )
    {% endif %}
),

{# Pre-filter numeric dimensional facts once to avoid double-scanning
   raw_sec_xbrl_facts. Both dimension_hashes and dimensional_facts
   branch from this CTE. #}
base_facts as (
    select *
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_facts') }}
    where is_numeric = true
        and (is_nil = false or is_nil is null)
        and value is not null
        and try_cast(value as float) is not null
        and dimensions is not null
        and array_size(dimensions) > 0
        {% if is_incremental() %}
            and accession_number in (select accession_number from filing_metadata)
        {% endif %}
),

{# Pre-compute dimension_hash per (accession_number, concept, context_ref).
   Snowflake doesn't support correlated subqueries with LATERAL FLATTEN,
   so we flatten once here, LISTAGG the sorted axis=member pairs, and
   join back to the main flatten. #}
dimension_hashes as (
    select
        f.accession_number,
        f.concept,
        f.context_ref,
        array_size(f.dimensions) as dimension_count,
        md5(
            listagg(
                d.value:axis::varchar || '=' || coalesce(d.value:member::varchar, d.value:value::varchar, ''),
                '|'
            ) within group (order by d.value:axis::varchar)
        ) as dimension_hash
    from base_facts f,
        lateral flatten(input => f.dimensions) d
    group by f.accession_number, f.concept, f.context_ref, array_size(f.dimensions)
),

dimensional_facts as (
    select
        f.accession_number,
        f.concept,
        f.concept_name,
        f.context_ref,
        f.label,
        f.terse_label,
        f.value,
        f.unit_ref,
        f.decimals,
        f.data_type,
        f.period:type::varchar as period_type,
        try_cast(f.period:start_date::varchar as date) as period_start_date,
        try_cast(f.period:end_date::varchar as date) as period_end_date,
        try_cast(f.period:instant::varchar as date) as period_instant,
        f.html_anchor_id,
        f.source_line,
        f.source_file,
        dh.dimension_count,
        dh.dimension_hash,
        d.value:axis::varchar as dimension_axis,
        d.value:axis_name::varchar as dimension_axis_name,
        d.value:member::varchar as dimension_member,
        d.value:member_name::varchar as dimension_member_name,
        d.value:member_label::varchar as dimension_member_label,
        d.value:type::varchar as dimension_type,
        d.value:value::varchar as typed_member_value
    from base_facts f
    inner join dimension_hashes dh
        on f.accession_number = dh.accession_number
        and f.concept = dh.concept
        and f.context_ref = dh.context_ref,
        lateral flatten(input => f.dimensions) d
),

concepts as (
    select
        c.accession_number,
        c.qname,
        c.balance
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_concepts') }} c
    where c.is_abstract = false
    {% if is_incremental() %}
        and c.accession_number in (select accession_number from filing_metadata)
    {% endif %}
),

enriched as (
    select
        md5(
            coalesce(f.accession_number, '') || '|'
            || coalesce(f.concept, '') || '|'
            || coalesce(f.context_ref, '') || '|'
            || coalesce(f.dimension_axis, '')
        ) as fact_id,

        {# Filing identifiers #}
        f.accession_number,
        fm.cik,
        fm.ticker,
        fm.company_name,
        fm.primary_document_url,
        fm.xbrl_instance_url,

        {# Filing info #}
        fm.form_type,
        fm.filing_date,
        fm.report_date,
        fm.fiscal_year_end,

        {# Fact data #}
        f.context_ref,
        f.concept,
        f.concept_name,
        f.label,
        f.terse_label,
        try_cast(f.value as float) as value,
        f.unit_ref,
        f.decimals,
        f.html_anchor_id,
        f.source_line,
        f.source_file,

        {# Period info — coalesce instant into start/end for uniform interface #}
        f.period_type,
        coalesce(f.period_start_date, f.period_instant) as period_start_date,
        coalesce(f.period_end_date, f.period_instant) as period_end_date,

        {# Dimension columns #}
        f.dimension_axis,
        f.dimension_axis_name,
        f.dimension_member,
        f.dimension_member_name,
        f.dimension_member_label,
        f.dimension_type,
        f.typed_member_value,
        f.dimension_count,
        f.dimension_hash,

        {# Derived flags #}
        case
            when f.concept ilike 'us-gaap:%'
                or f.concept ilike 'ifrs-full:%'
                or f.concept ilike 'dei:%'
            then true
            else false
        end as is_gaap,

        co.balance,

        {# Metadata #}
        'sec_edgar' as source_system,
        fm.extraction_timestamp as ingested_at,
        fm.extraction_timestamp as updated_at,
        md5(
            coalesce(f.accession_number, '') || '|'
            || coalesce(f.concept, '') || '|'
            || coalesce(f.context_ref, '') || '|'
            || coalesce(f.value, '') || '|'
            || coalesce(f.unit_ref, '') || '|'
            || coalesce(f.dimension_axis, '') || '|'
            || coalesce(f.dimension_member, '')
        ) as source_row_hash

    from dimensional_facts f
    inner join filing_metadata fm
        on f.accession_number = fm.accession_number
    left join concepts co
        on f.accession_number = co.accession_number
        and f.concept = co.qname
)

select *
from enriched
{# Dedup: one row per (filing, concept, context, dimension_axis) #}
qualify row_number() over (
    partition by accession_number, concept, context_ref, dimension_axis
    order by ingested_at desc
) = 1
