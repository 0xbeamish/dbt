{{
    config(
        materialized="incremental",
        unique_key=["presentation_id"],
        incremental_strategy="merge",
        cluster_by=["accession_number"],
        database="BRONZE",
        snowflake_warehouse="EQUITIES_XS",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

{#
    Staging layer: SEC EDGAR XBRL Presentation Linkbase

    Joins presentation relationships to statement role metadata.
    One row per (accession_number, child_concept, role_uri, parent_concept).
    Standalone building block — not joined to facts at this layer.

    Sources: DLT_LANDING.raw_sec_xbrl_filings
             (presentation_relationships, statement_roles, filing_metadata)
#}

with filing_metadata as (
    select
        fm.accession_number,
        fm.extraction_timestamp
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_filing_metadata') }} fm
    {% if is_incremental() %}
    where fm.extraction_timestamp > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
        from {{ this }}
    )
    {% endif %}
),

presentation as (
    select
        pr.accession_number,
        pr.role_uri,
        pr.child_concept,
        pr.parent_concept,
        pr."ORDER" as presentation_order,
        pr.preferred_label_role,
        pr.priority
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_presentation_relationships') }} pr
    {% if is_incremental() %}
    where pr.accession_number in (select accession_number from filing_metadata)
    {% endif %}
),

statement_roles as (
    select
        sr.accession_number,
        sr.role_uri,
        sr.category,
        sr.description as statement_description
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_statement_roles') }} sr
    {% if is_incremental() %}
    where sr.accession_number in (select accession_number from filing_metadata)
    {% endif %}
),

enriched as (
    select
        md5(
            coalesce(pr.accession_number, '') || '|'
            || coalesce(pr.child_concept, '') || '|'
            || coalesce(pr.role_uri, '') || '|'
            || coalesce(pr.parent_concept, '')
        ) as presentation_id,

        pr.accession_number,
        pr.role_uri,
        pr.child_concept,
        pr.parent_concept,
        pr.presentation_order,
        pr.preferred_label_role,
        pr.priority,

        sr.category,
        sr.statement_description,

        fm.extraction_timestamp as ingested_at

    from presentation pr
    inner join filing_metadata fm
        on pr.accession_number = fm.accession_number
    left join statement_roles sr
        on pr.accession_number = sr.accession_number
        and pr.role_uri = sr.role_uri
),

{#
    Statement type classification via anchor concepts.
    Each (accession_number, role_uri) is classified by the presence of
    concepts that are definitionally unique to one statement type.
    Promotion: if no role is classified as income_statement but one contains
    ComprehensiveIncomeNetOfTax, promote it — that's a combined IS+CI filing.
#}
role_anchors as (
    select
        accession_number,
        role_uri,
        {# -- Note: ifrs-full:ProfitLoss intentionally excluded — it appears
              in CF roles (indirect method starting line), and since IS is checked
              first in the cascade, it would misclassify CF statements as IS.
              Same reason us-gaap:NetIncomeLoss is not an IS anchor. -- #}
        max(case when child_concept in (
            'us-gaap:OperatingIncomeLoss',
            'us-gaap:EarningsPerShareBasic',
            'us-gaap:IncomeLossFromContinuingOperationsBeforeIncomeTaxesExtraordinaryItemsNoncontrollingInterest',
            'us-gaap:GrossProfit',
            'us-gaap:Revenues',
            'us-gaap:InterestExpense',
            'ifrs-full:Revenue',
            'ifrs-full:GrossProfit',
            'ifrs-full:ProfitLossFromOperatingActivities',
            'ifrs-full:BasicEarningsLossPerShare'
        ) then 1 else 0 end) as has_is_anchor,
        max(case when child_concept in (
            'us-gaap:Assets',
            'ifrs-full:Assets'
        ) then 1 else 0 end) as has_bs_anchor,
        max(case when child_concept in (
            'us-gaap:NetCashProvidedByUsedInOperatingActivities',
            'us-gaap:NetCashProvidedByUsedInOperatingActivitiesContinuingOperations',
            'ifrs-full:CashFlowsFromUsedInOperatingActivities'
        ) then 1 else 0 end) as has_cf_anchor,
        max(case when child_concept in (
            'us-gaap:ComprehensiveIncomeNetOfTax',
            'ifrs-full:ComprehensiveIncome'
        ) then 1 else 0 end) as has_ci_anchor
    from enriched
    where category = 'Statement'
      and statement_description not ilike '%parenthetical%'
      and statement_description not ilike '%, Parent%'
    group by accession_number, role_uri
),

classified as (
    select
        accession_number,
        role_uri,
        case
            when has_is_anchor = 1 then 'income_statement'
            when has_bs_anchor = 1 then 'balance_sheet'
            when has_cf_anchor = 1 then 'cash_flow'
            else null
        end as statement_type_raw,
        has_ci_anchor
    from role_anchors
),

promoted as (
    select
        accession_number,
        role_uri,
        case
            when statement_type_raw is null
                and has_ci_anchor = 1
                and sum(case when statement_type_raw = 'income_statement' then 1 else 0 end)
                    over (partition by accession_number) = 0
                then 'income_statement'
            else statement_type_raw
        end as statement_type
    from classified
)

select
    e.presentation_id,
    e.accession_number,
    e.role_uri,
    e.child_concept,
    e.parent_concept,
    e.presentation_order,
    e.preferred_label_role,
    e.priority,
    e.category,
    e.statement_description,
    p.statement_type,
    e.ingested_at
from enriched e
left join promoted p
    on e.accession_number = p.accession_number
    and e.role_uri = p.role_uri
qualify row_number() over (
    partition by e.accession_number, e.child_concept, e.role_uri, e.parent_concept
    order by e.ingested_at desc
) = 1
