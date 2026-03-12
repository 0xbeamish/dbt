{{
    config(
        materialized="incremental",
        unique_key=["cik", "fiscal_year", "fiscal_period"],
        incremental_strategy="delete+insert",
        cluster_by=["cik", "fiscal_year"],
        database="GOLD",
        snowflake_warehouse="EQUITIES_L",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

/*
    Gold layer: Statement Tree

    Rendering scaffold for financial statement reconstruction. Joins
    silver_presentation_tree to gold_representative_filings to produce
    the ordered line items for each (cik, fiscal_year, fiscal_period, statement_type).

    Includes:
      - Label resolution from raw_sec_xbrl_labels (preferred → standard fallback)
      - Derived metric injection (margins after anchor concepts)
      - row_type classification (header, line_item, derived_metric)

    Incremental: delete+insert by (cik, fiscal_year, fiscal_period) with
    3-day trigger window. Recomputes full groups when triggered.

    Grain: one row per (cik, fiscal_year, fiscal_period, statement_type, concept, sort_path)
    Source: ref('silver_presentation_tree'), ref('gold_representative_filings'),
            source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_labels')
*/

with representative as (
    select *
    from {{ ref('gold_representative_filings') }}
),

tree_raw as (
    select
        t.accession_number,
        t.role_uri,
        t.statement_type,
        t.statement_description,
        t.concept,
        t.parent_concept,
        t.depth,
        t.sort_path,
        t.is_abstract,
        t.presentation_order,
        t.preferred_label_role,
        t.ingested_at,
        r.cik,
        r.ticker,
        r.company_name,
        r.fiscal_year,
        r.fiscal_period
    from {{ ref('silver_presentation_tree') }} t
    inner join representative r
        on t.accession_number = r.accession_number
    {% if is_incremental() %}
    where t.ingested_at > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
        from {{ this }}
    )
    {% endif %}
),

/* Label resolution: preferred label role → standard fallback */
preferred_labels as (
    select
        accession_number,
        concept_qname,
        label_role,
        label_text
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_labels') }}
    where language = 'en-US'
      and accession_number in (select distinct accession_number from tree_raw)
),

/* Terse labels (separate join) */
terse_labels as (
    select
        accession_number,
        concept_qname,
        label_text as terse_label
    from preferred_labels
    where label_role = 'http://www.xbrl.org/2003/role/terseLabel'
),

/* Standard labels for fallback */
standard_labels as (
    select
        accession_number,
        concept_qname,
        label_text as standard_label
    from preferred_labels
    where label_role = 'http://www.xbrl.org/2003/role/label'
),

tree_with_labels as (
    select
        t.*,
        coalesce(pl.label_text, sl.standard_label) as label,
        tl.terse_label
    from tree_raw t
    left join preferred_labels pl
        on t.accession_number = pl.accession_number
        and t.concept = pl.concept_qname
        and t.preferred_label_role = pl.label_role
    left join standard_labels sl
        on t.accession_number = sl.accession_number
        and t.concept = sl.concept_qname
    left join terse_labels tl
        on t.accession_number = tl.accession_number
        and t.concept = tl.concept_qname
),

/* Find anchor concepts for derived metric injection */
anchors as (
    select
        cik, fiscal_year, fiscal_period,
        concept, sort_path, depth, statement_description,
        accession_number, role_uri, ingested_at,
        ticker, company_name
    from tree_with_labels
    where statement_type = 'income_statement'
      and concept in (
          'us-gaap:GrossProfit',
          'us-gaap:OperatingIncomeLoss',
          'us-gaap:NetIncomeLoss'
      )
),

/* Inject derived metric rows after their anchor concepts */
injected_metrics as (
    select
        a.cik,
        a.ticker,
        a.company_name,
        a.fiscal_year,
        a.fiscal_period,
        a.accession_number,
        a.role_uri,
        'income_statement' as statement_type,
        a.statement_description,
        derived.concept,
        null::varchar as parent_concept,
        derived.label,
        derived.terse_label,
        a.depth,
        a.sort_path || '.zzz' as sort_path,
        false as is_abstract,
        null::integer as presentation_order,
        null::varchar as preferred_label_role,
        a.ingested_at
    from anchors a
    inner join (
        select 'us-gaap:GrossProfit' as anchor, 'artemis:GrossMargin' as concept,
               'Gross Margin' as label, 'Gross Margin' as terse_label
        union all
        select 'us-gaap:OperatingIncomeLoss', 'artemis:OperatingMargin',
               'Operating Margin', 'Operating Margin'
        union all
        select 'us-gaap:NetIncomeLoss', 'artemis:NetMargin',
               'Net Margin', 'Net Margin'
    ) derived
        on a.concept = derived.anchor
),

/* Union tree rows with injected metrics */
combined as (
    select
        cik, ticker, company_name, fiscal_year, fiscal_period,
        accession_number, role_uri, statement_type, statement_description,
        concept, parent_concept, label, terse_label,
        depth, sort_path, is_abstract, presentation_order,
        preferred_label_role, ingested_at,
        case
            when is_abstract then 'header'
            else 'line_item'
        end as row_type
    from tree_with_labels

    union all

    select
        cik, ticker, company_name, fiscal_year, fiscal_period,
        accession_number, role_uri, statement_type, statement_description,
        concept, parent_concept, label, terse_label,
        depth, sort_path, is_abstract, presentation_order,
        preferred_label_role, ingested_at,
        'derived_metric' as row_type
    from injected_metrics
)

select
    md5(
        coalesce(cast(cik as varchar), '') || '|'
        || coalesce(cast(fiscal_year as varchar), '') || '|'
        || coalesce(fiscal_period, '') || '|'
        || coalesce(statement_type, '') || '|'
        || coalesce(concept, '') || '|'
        || coalesce(sort_path, '')
    ) as tree_row_id,
    cik,
    ticker,
    company_name,
    fiscal_year,
    fiscal_period,
    accession_number,
    role_uri,
    statement_type,
    statement_description,
    concept,
    parent_concept,
    label,
    terse_label,
    depth,
    sort_path,
    is_abstract,
    row_type,
    preferred_label_role,
    ingested_at
from combined
