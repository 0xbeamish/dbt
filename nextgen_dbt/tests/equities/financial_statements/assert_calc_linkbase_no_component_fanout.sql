-- Tests that the curated list + priority tiebreaker produces unique group_concept
-- per component within each (accession_number, role_uri).
-- Detects same-tier ties: two curated totals at the same priority claiming the
-- same component, which would make the row_number() tiebreaker non-deterministic.
-- SYNC: curated list + priority CASE must match gold_statement_tree.sql calc_groups CTE
with prioritized as (
    select
        accession_number,
        role_uri,
        component_concept,
        total_concept,
        case total_concept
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
        end as priority
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_calculation_relationships') }}
    where total_concept in (
        'us-gaap:AssetsCurrent', 'us-gaap:AssetsNoncurrent',
        'us-gaap:LiabilitiesCurrent', 'us-gaap:LiabilitiesNoncurrent',
        'us-gaap:StockholdersEquity',
        'us-gaap:Revenues', 'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax',
        'us-gaap:OperatingExpenses', 'us-gaap:CostsAndExpenses',
        'us-gaap:NetCashProvidedByUsedInOperatingActivities',
        'us-gaap:NetCashProvidedByUsedInInvestingActivities',
        'us-gaap:NetCashProvidedByUsedInFinancingActivities',
        'us-gaap:Liabilities', 'us-gaap:Assets',
        'us-gaap:LiabilitiesAndStockholdersEquity'
    )
),

-- Find the winning priority tier per component, then check if multiple
-- totals share that same tier (non-deterministic tiebreaker)
best_tier as (
    select
        accession_number,
        role_uri,
        component_concept,
        min(priority) as best_priority
    from prioritized
    group by 1, 2, 3
)

select
    p.accession_number,
    p.role_uri,
    p.component_concept,
    p.priority,
    count(distinct p.total_concept) as total_count
from prioritized p
inner join best_tier b
    on p.accession_number = b.accession_number
    and p.role_uri = b.role_uri
    and p.component_concept = b.component_concept
    and p.priority = b.best_priority
group by 1, 2, 3, 4
having count(distinct p.total_concept) > 1
