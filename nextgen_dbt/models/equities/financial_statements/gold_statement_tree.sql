{{
    config(
        materialized="incremental",
        unique_key=["cik", "fiscal_year", "fiscal_period"],
        incremental_strategy="delete+insert",
        cluster_by=["cik", "fiscal_year"],
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="SEC_EDGAR",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

/*
    Gold layer: Statement Tree (Dual Reference Tree approach)

    Uses two reference filings per company — latest annual filing (10-K/20-F/40-F)
    for annual periods (FY) and latest quarterly filing (10-Q) for quarterly
    periods (Q1-Q4, YTD) — as the canonical presentation scaffold. Cross-joins each reference tree with its applicable
    periods from gold_representative_filings.
    Supplements representative filing periods with 8-K-only periods that have
    >= 10 facts, enabling Q4 visibility before the 10-K is filed.

    If a company has only one filing type (e.g., only 10-K), that tree is used
    as fallback for both period classes.

    Includes:
      - Label resolution from raw_sec_xbrl_labels (preferred → standard fallback)
      - Derived metric injection (margins after anchor concepts)
      - row_type classification (header, line_item, derived_metric)
      - Totals-first display: is_total, group_concept from calc linkbase
      - sort_path reordering: Tier-1 totals use .- prefix, Tier-2 anchored to first Tier-1 child (.-- prefix)
      - xbrl_sort_path preserves original XBRL presentation order for traceability

    Incremental: delete+insert by (cik, fiscal_year, fiscal_period).
    Incremental runs only add new periods. Reference tree changes
    require --full-refresh.

    Grain: one row per (cik, fiscal_year, fiscal_period, statement_type, concept, sort_path)
    Note: sort_path, xbrl_sort_path, label, depth are invariant across periods
    within a tree class (all quarters share the 10-Q tree, all FYs share the 10-K tree).
    accession_number refers to the reference filing (10-K or 10-Q), not the period's filing.

    Source: ref('silver_presentation_tree'), ref('gold_representative_filings'),
            source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_labels')
*/

with all_representative_filings as (
    select * from {{ ref('gold_representative_filings') }}
),

reference_filing as (
    select
        cik,
        ticker,
        company_name,
        accession_number,
        case when form_type in ('10-K', '20-F', '40-F') then 'annual' else 'quarterly' end as tree_class
    from all_representative_filings
    where form_type in ('10-K', '10-Q', '20-F', '40-F')
    qualify row_number() over (
        partition by cik,
            case when form_type in ('10-K', '20-F', '40-F') then 'annual' else 'quarterly' end
        order by fiscal_year desc, fiscal_period desc
    ) = 1
),

/* Fallback: if a company has only one tree class, duplicate it for the other */
reference_filing_with_fallback as (
    select * from reference_filing
    union all
    select cik, ticker, company_name, accession_number,
        case when tree_class = 'annual' then 'quarterly' else 'annual' end
    from reference_filing
    where cik in (
        select cik from reference_filing
        group by cik having count(distinct tree_class) = 1
    )
),

ref_tree_raw as (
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
        r.tree_class
    from {{ ref('silver_presentation_tree') }} t
    inner join reference_filing_with_fallback r
        on t.accession_number = r.accession_number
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
      and accession_number in (select distinct accession_number from ref_tree_raw)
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
    from ref_tree_raw t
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
        cik,
        concept, sort_path, depth, statement_description,
        accession_number, role_uri, ingested_at,
        ticker, company_name,
        tree_class
    from tree_with_labels
    where statement_type = 'income_statement'
      and concept in (
          'us-gaap:GrossProfit',
          'us-gaap:OperatingIncomeLoss',
          'us-gaap:NetIncomeLoss',
          'ifrs-full:GrossProfit',
          'ifrs-full:ProfitLossFromOperatingActivities',
          'ifrs-full:ProfitLoss'
      )
),

/* Inject derived metric rows after their anchor concepts */
injected_metrics as (
    select
        a.cik,
        a.ticker,
        a.company_name,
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
        a.ingested_at,
        a.tree_class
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
        union all
        select 'ifrs-full:GrossProfit', 'artemis:GrossMargin',
               'Gross Margin', 'Gross Margin'
        union all
        select 'ifrs-full:ProfitLossFromOperatingActivities', 'artemis:OperatingMargin',
               'Operating Margin', 'Operating Margin'
        union all
        select 'ifrs-full:ProfitLoss', 'artemis:NetMargin',
               'Net Margin', 'Net Margin'
    ) derived
        on a.concept = derived.anchor
    /* If a CIK ever has both us-gaap and ifrs-full anchors for the same
       metric class in one tree (0 in current prod), prefer us-gaap to avoid
       emitting two artemis:* scaffold rows in the rendered statement. */
    qualify row_number() over (
        partition by a.cik, a.tree_class, derived.concept
        order by case when a.concept like 'us-gaap:%' then 0 else 1 end
    ) = 1
),

/* EBITDA metrics: anchored to OperatingIncomeLoss but positioned at bottom of IS */
ebitda_injection as (
    select
        a.cik, a.ticker, a.company_name,
        a.accession_number, a.role_uri,
        'income_statement' as statement_type,
        a.statement_description,
        derived.concept,
        null::varchar as parent_concept,
        derived.label,
        derived.terse_label,
        0 as depth,
        derived.sort_path,
        false as is_abstract,
        null::integer as presentation_order,
        null::varchar as preferred_label_role,
        a.ingested_at,
        a.tree_class
    from anchors a
    cross join (
        select 'artemis:EBITDA' as concept, 'EBITDA' as label, 'EBITDA' as terse_label, 'zzz.EBITDA' as sort_path
        union all
        select 'artemis:EBITDAMargin', 'EBITDA Margin', 'EBITDA Margin', 'zzz.EBITDAMargin'
        union all
        select 'artemis:FCF', 'Free Cash Flow', 'Free Cash Flow', 'zzz.FCF'
        union all
        select 'artemis:FCFMargin', 'FCF Margin', 'FCF Margin', 'zzz.FCFMargin'
    ) derived
    where a.concept in (
        'us-gaap:OperatingIncomeLoss',
        'ifrs-full:ProfitLossFromOperatingActivities'
    )
    /* Hardcoded sort_path here means a dual-anchor CIK would emit identical
       tree_row_id values and break the unique test. Prefer us-gaap if both
       coexist (0 in current prod, but the structural invariant isn't
       enforced upstream). */
    qualify row_number() over (
        partition by a.cik, a.tree_class, derived.concept
        order by case when a.concept like 'us-gaap:%' then 0 else 1 end
    ) = 1
),

/* Union tree rows with injected metrics — this is the reference tree scaffold */
ref_tree as (
    select
        cik, ticker, company_name,
        accession_number, role_uri, statement_type, statement_description,
        concept, parent_concept, label, terse_label,
        depth, sort_path, is_abstract, presentation_order,
        preferred_label_role, ingested_at,
        tree_class,
        case
            when is_abstract then 'header'
            else 'line_item'
        end as row_type
    from tree_with_labels

    union all

    select
        cik, ticker, company_name,
        accession_number, role_uri, statement_type, statement_description,
        concept, parent_concept, label, terse_label,
        depth, sort_path, is_abstract, presentation_order,
        preferred_label_role, ingested_at,
        tree_class,
        'derived_metric' as row_type
    from injected_metrics

    union all

    select
        cik, ticker, company_name,
        accession_number, role_uri, statement_type, statement_description,
        concept, parent_concept, label, terse_label,
        depth, sort_path, is_abstract, presentation_order,
        preferred_label_role, ingested_at,
        tree_class,
        'derived_metric' as row_type
    from ebitda_injection
),

/* Calculation linkbase: explicit total → component relationships */
calc_relationships as (
    select
        accession_number,
        role_uri,
        total_concept,
        component_concept
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_calculation_relationships') }}
    where accession_number in (select distinct accession_number from ref_tree_raw)
),

/* is_total: any concept that has components summing into it (full linkbase) */
calc_totals as (
    select distinct accession_number, role_uri, total_concept
    from calc_relationships
),

/* group_concept: curated list of major section totals with priority tiebreaker.
   Tier 1 = most specific subtotals, Tier 2 = mid-level, Tier 3 = grand totals.
   QUALIFY picks the most specific total when a component has multiple matches.
   SYNC: curated list + priority CASE must match assert_calc_linkbase_no_component_fanout.sql */
calc_groups as (
    select accession_number, role_uri, component_concept, total_concept
    from calc_relationships
    where total_concept in (
        'us-gaap:AssetsCurrent',
        'us-gaap:AssetsNoncurrent',
        'us-gaap:LiabilitiesCurrent',
        'us-gaap:LiabilitiesNoncurrent',
        'us-gaap:StockholdersEquity',
        'us-gaap:Revenues',
        'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax',
        'us-gaap:OperatingExpenses',
        'us-gaap:CostsAndExpenses',
        'us-gaap:NetCashProvidedByUsedInOperatingActivities',
        'us-gaap:NetCashProvidedByUsedInInvestingActivities',
        'us-gaap:NetCashProvidedByUsedInFinancingActivities',
        'us-gaap:Liabilities',
        'us-gaap:Assets',
        'us-gaap:LiabilitiesAndStockholdersEquity'
    )
    qualify row_number() over (
        partition by accession_number, role_uri, component_concept
        order by case total_concept
            when 'us-gaap:AssetsCurrent' then 1
            when 'us-gaap:AssetsNoncurrent' then 1
            when 'us-gaap:LiabilitiesCurrent' then 1
            when 'us-gaap:LiabilitiesNoncurrent' then 1
            when 'us-gaap:StockholdersEquity' then 1
            when 'us-gaap:Revenues' then 1
            when 'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax' then 1
            when 'us-gaap:OperatingExpenses' then 1
            when 'us-gaap:CostsAndExpenses' then 1
            when 'us-gaap:NetCashProvidedByUsedInOperatingActivities' then 1
            when 'us-gaap:NetCashProvidedByUsedInInvestingActivities' then 1
            when 'us-gaap:NetCashProvidedByUsedInFinancingActivities' then 1
            when 'us-gaap:Liabilities' then 2
            when 'us-gaap:Assets' then 2
            when 'us-gaap:LiabilitiesAndStockholdersEquity' then 3
            else 4
        end
    ) = 1
),

/* Promotion tiers: which concepts get sort_path reordered and at what priority.
   Tier 1 = leaf subtotals (promoted via .- prefix on last sort_path segment)
   Tier 2 = mid-level BS totals (anchored to first Tier-1 child's position via .-- prefix)
   SYNC: concept list is a subset of calc_groups above (excludes Tier 3) */
promotion_tiers as (
    select concept, tier
    from (values
        ('us-gaap:AssetsCurrent',                                          1),
        ('us-gaap:AssetsNoncurrent',                                       1),
        ('us-gaap:LiabilitiesCurrent',                                     1),
        ('us-gaap:LiabilitiesNoncurrent',                                  1),
        ('us-gaap:StockholdersEquity',                                     1),
        ('us-gaap:Revenues',                                               1),
        ('us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax',    1),
        ('us-gaap:OperatingExpenses',                                      1),
        ('us-gaap:CostsAndExpenses',                                       1),
        ('us-gaap:NetCashProvidedByUsedInOperatingActivities',             1),
        ('us-gaap:NetCashProvidedByUsedInInvestingActivities',             1),
        ('us-gaap:NetCashProvidedByUsedInFinancingActivities',             1),
        ('us-gaap:Assets',                                                 2),
        ('us-gaap:Liabilities',                                            2)
    ) as t(concept, tier)
),

/* Tier-1 promoted positions: prefix last sort_path segment with -
   e.g. 001.002.006 → 001.002.-006 (sorts before 001.002.000) */
tier1_promoted as (
    select
        t.accession_number,
        t.role_uri,
        t.concept,
        regexp_replace(t.sort_path, '\\.([0-9]+)$', '.-\\1') as promoted_sort_path
    from ref_tree t
    inner join calc_groups cg_as_parent
        on t.accession_number = cg_as_parent.accession_number
        and t.role_uri = cg_as_parent.role_uri
        and t.concept = cg_as_parent.total_concept
    inner join promotion_tiers pt
        on t.concept = pt.concept
    where pt.tier = 1
      and t.row_type = 'line_item'
    qualify row_number() over (
        partition by t.accession_number, t.role_uri, t.concept
        order by t.sort_path
    ) = 1
),

/* Tier-2 anchored positions: find min Tier-1 child's promoted sort_path,
   replace .- with .-- so Tier-2 parent sorts before its Tier-1 children.
   e.g. AssetsCurrent at 001.002.-003 → Assets at 001.002.--003 */
tier2_anchors as (
    select
        cg.accession_number,
        cg.role_uri,
        cg.total_concept,
        regexp_replace(min(t1.promoted_sort_path), '\\.-([0-9]+)$', '.--\\1') as promoted_sort_path
    from calc_groups cg
    inner join promotion_tiers pt
        on cg.total_concept = pt.concept
        and pt.tier = 2
    inner join tier1_promoted t1
        on cg.accession_number = t1.accession_number
        and cg.role_uri = t1.role_uri
        and cg.component_concept = t1.concept
    group by 1, 2, 3
),

/* Enrich tree with totals-first display metadata from calculation linkbase.
   calc_totals: concept IS a total (has components) → is_total = true
   calc_groups: concept belongs to a curated section total → group_concept
   tier1/tier2: promoted totals get reordered sort_path */
ref_tree_enriched as (
    select
        t.cik, t.ticker, t.company_name,
        t.accession_number, t.role_uri, t.statement_type, t.statement_description,
        t.concept, t.parent_concept, t.label, t.terse_label,
        t.depth, t.is_abstract, t.presentation_order,
        t.preferred_label_role, t.ingested_at, t.row_type, t.tree_class,
        case
            when t.row_type = 'line_item'
             and ct.total_concept is not null
            then true
            else false
        end as is_total,
        /* A row can be both is_total=true AND have a non-null group_concept
           (e.g. AssetsCurrent is a total with components, but also a component of Assets).
           Both columns are independently correct. */
        case
            when t.row_type in ('line_item', 'derived_metric')
            then cg.total_concept
            else null
        end as group_concept,
        t.sort_path as xbrl_sort_path,
        case
            when t1.promoted_sort_path is not null
            then t1.promoted_sort_path
            when t2.promoted_sort_path is not null
            then t2.promoted_sort_path
            else t.sort_path
        end as sort_path
    from ref_tree t
    left join calc_totals ct
        on t.accession_number = ct.accession_number
        and t.role_uri = ct.role_uri
        and t.concept = ct.total_concept
    left join calc_groups cg
        on t.accession_number = cg.accession_number
        and t.role_uri = cg.role_uri
        and t.concept = cg.component_concept
    left join tier1_promoted t1
        on t.accession_number = t1.accession_number
        and t.role_uri = t1.role_uri
        and t.concept = t1.concept
    left join tier2_anchors t2
        on t.accession_number = t2.accession_number
        and t.role_uri = t2.role_uri
        and t.concept = t2.total_concept
),

/* All periods each company has filings for, plus 8-K-only periods with sufficient fact density */
available_periods as (
    select distinct cik, fiscal_year, fiscal_period
    from all_representative_filings f
    {% if is_incremental() %}
    where not exists (
        select 1 from {{ this }} e
        where e.cik = f.cik
          and e.fiscal_year = f.fiscal_year
          and e.fiscal_period = f.fiscal_period
    )
    {% endif %}

    union all

    /* Supplemental 8-K-only periods: surfaces periods (e.g. Q4 before 10-K is filed)
       where no representative filing exists yet. Anti-join guarantees no overlap with
       the primary branch above. Scans silver_facts_final filtered to form_type='8-K'.
       When the 10-K eventually arrives, these rows persist until --full-refresh, but
       the tree scaffold is identical (comes from the reference filing, not this CTE). */
    select cik, fiscal_year, fiscal_period
    from {{ ref('silver_facts_final') }} sff
    where form_type = '8-K'
      and fiscal_year is not null
      and fiscal_period is not null
      and fiscal_period != 'OTHER'
      and not exists (
          select 1 from all_representative_filings arf
          where arf.cik = sff.cik
            and arf.fiscal_year = sff.fiscal_year
            and arf.fiscal_period = sff.fiscal_period
      )
    {% if is_incremental() %}
      and not exists (
          select 1 from {{ this }} e
          where e.cik = sff.cik
            and e.fiscal_year = sff.fiscal_year
            and e.fiscal_period = sff.fiscal_period
      )
    {% endif %}
    group by cik, fiscal_year, fiscal_period
    having count(*) >= 10
),

/* Cross-join: stamp each reference tree onto its applicable periods */
stamped as (
    select
        p.fiscal_year,
        p.fiscal_period,
        t.*
    from ref_tree_enriched t
    inner join available_periods p
        on t.cik = p.cik
        and t.tree_class = case
            when p.fiscal_period = 'FY' then 'annual'
            else 'quarterly'
        end
)

select
    md5(
        coalesce(cast(cik as varchar), '') || '|'
        || coalesce(cast(fiscal_year as varchar), '') || '|'
        || coalesce(fiscal_period, '') || '|'
        || coalesce(statement_type, '') || '|'
        || coalesce(concept, '') || '|'
        || coalesce(xbrl_sort_path, '')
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
    xbrl_sort_path,
    is_abstract,
    row_type,
    is_total,
    group_concept,
    preferred_label_role,
    tree_class,
    ingested_at
from stamped
