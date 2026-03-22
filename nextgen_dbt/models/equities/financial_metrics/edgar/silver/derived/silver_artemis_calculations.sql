{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik"],
        database="SILVER",
        snowflake_warehouse="EQUITIES_XS",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

{#
    Silver derivation layer: Artemis custom calculations

    Derives margin ratios and custom metrics from reported/derived facts:
      - artemis:GrossMargin = GrossProfit / Revenue
      - artemis:OperatingMargin = OperatingIncomeLoss / Revenue
      - artemis:NetMargin = NetIncomeLoss / Revenue
      - artemis:EBITDA = OperatingIncomeLoss + D&A
      - artemis:EBITDAMargin = EBITDA / Revenue
      - artemis:FCF = OCF - CapEx
      - artemis:FCFMargin = FCF / Revenue

    Revenue resolution:
      1. us-gaap:Revenues (preferred)
      2. us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax
      3. us-gaap:RevenueFromContractWithCustomerIncludingAssessedTax

    D&A resolution waterfall:
      1. us-gaap:DepreciationDepletionAndAmortization (preferred)
      2. us-gaap:DepreciationAndAmortization (fallback)
      3. us-gaap:Depreciation + us-gaap:AmortizationOfIntangibleAssets (sum fallback)

    OCF resolution waterfall:
      1. us-gaap:NetCashProvidedByUsedInOperatingActivities (preferred)
      2. us-gaap:NetCashProvidedByUsedInOperatingActivitiesContinuingOperations (fallback)

    CapEx resolution waterfall:
      1. us-gaap:PaymentsToAcquirePropertyPlantAndEquipment (preferred)
      2. us-gaap:PaymentsToAcquireProductiveAssets (fallback)
      3. us-gaap:PaymentsForCapitalImprovements (fallback)

    Only produces rows where both numerator and denominator are present
    and denominator is non-zero.

    Incremental strategy:
      - Trigger: 3-day window identifies groups with new data
      - Components: unbounded lookup fetches all concepts for triggered groups
      - Full refresh: scans all data from silver_facts_q4_ytd

    Source: ref('silver_facts_q4_ytd')
#}

with base as (
    select *
    from {{ ref('silver_facts_q4_ytd') }}
    where concept in (
          'us-gaap:Revenues',
          'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax',
          'us-gaap:RevenueFromContractWithCustomerIncludingAssessedTax',
          'us-gaap:GrossProfit',
          'us-gaap:OperatingIncomeLoss',
          'us-gaap:NetIncomeLoss',
          'us-gaap:DepreciationDepletionAndAmortization',
          'us-gaap:DepreciationAndAmortization',
          'us-gaap:Depreciation',
          'us-gaap:AmortizationOfIntangibleAssets',
          'us-gaap:NetCashProvidedByUsedInOperatingActivities',
          'us-gaap:NetCashProvidedByUsedInOperatingActivitiesContinuingOperations',
          'us-gaap:PaymentsToAcquirePropertyPlantAndEquipment',
          'us-gaap:PaymentsToAcquireProductiveAssets',
          'us-gaap:PaymentsForCapitalImprovements'
      )
      and dimension_key = 'undimensioned'
      and is_numeric = true
      and numeric_value is not null
),

{% if is_incremental() %}
triggered_groups as (
    select distinct
        cik,
        fiscal_year,
        fiscal_period,
        fiscal_year_end
    from base
    where ingested_at > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
        from {{ this }}
    )
),

components as (
    select b.*
    from base b
    inner join triggered_groups g
        on b.cik = g.cik
        and b.fiscal_year = g.fiscal_year
        and b.fiscal_period = g.fiscal_period
        and b.fiscal_year_end = g.fiscal_year_end
),
{% else %}
components as (
    select * from base
),
{% endif %}

pivoted as (
    select
        cik,
        fiscal_year,
        fiscal_period,

        {# -- Revenue: prefer Revenues, fall back to RevenueFromContract -- #}
        coalesce(
            max(case when concept = 'us-gaap:Revenues' then numeric_value end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax' then numeric_value end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerIncludingAssessedTax' then numeric_value end)
        ) as revenue,

        max(case when concept = 'us-gaap:GrossProfit' then numeric_value end) as gross_profit,
        max(case when concept = 'us-gaap:OperatingIncomeLoss' then numeric_value end) as operating_income,
        max(case when concept = 'us-gaap:NetIncomeLoss' then numeric_value end) as net_income,

        {# -- D&A: waterfall resolution for EBITDA -- #}
        coalesce(
            max(case when concept = 'us-gaap:DepreciationDepletionAndAmortization' then numeric_value end),
            max(case when concept = 'us-gaap:DepreciationAndAmortization' then numeric_value end),
            nullif(
                coalesce(max(case when concept = 'us-gaap:Depreciation' then numeric_value end), 0)
                + coalesce(max(case when concept = 'us-gaap:AmortizationOfIntangibleAssets' then numeric_value end), 0),
                0
            )
        ) as depreciation_and_amortization,

        {# -- OCF: waterfall resolution for FCF -- #}
        coalesce(
            max(case when concept = 'us-gaap:NetCashProvidedByUsedInOperatingActivities' then numeric_value end),
            max(case when concept = 'us-gaap:NetCashProvidedByUsedInOperatingActivitiesContinuingOperations' then numeric_value end)
        ) as ocf,

        {# -- CapEx: waterfall resolution for FCF (reported as positive in XBRL; FCF = OCF - CapEx) -- #}
        coalesce(
            max(case when concept = 'us-gaap:PaymentsToAcquirePropertyPlantAndEquipment' then numeric_value end),
            max(case when concept = 'us-gaap:PaymentsToAcquireProductiveAssets' then numeric_value end),
            max(case when concept = 'us-gaap:PaymentsForCapitalImprovements' then numeric_value end)
        ) as capex,

        {# -- Metadata: prefer Revenues, fall back to RevenueFromContract, then OperatingIncomeLoss -- #}
        coalesce(
            max(case when concept = 'us-gaap:Revenues' then ticker end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax' then ticker end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerIncludingAssessedTax' then ticker end),
            max(case when concept = 'us-gaap:OperatingIncomeLoss' then ticker end)
        ) as ticker,
        coalesce(
            max(case when concept = 'us-gaap:Revenues' then company_name end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax' then company_name end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerIncludingAssessedTax' then company_name end),
            max(case when concept = 'us-gaap:OperatingIncomeLoss' then company_name end)
        ) as company_name,
        coalesce(
            max(case when concept = 'us-gaap:Revenues' then fiscal_year_end end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax' then fiscal_year_end end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerIncludingAssessedTax' then fiscal_year_end end),
            max(case when concept = 'us-gaap:OperatingIncomeLoss' then fiscal_year_end end)
        ) as fiscal_year_end,
        coalesce(
            max(case when concept = 'us-gaap:Revenues' then period_type end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax' then period_type end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerIncludingAssessedTax' then period_type end),
            max(case when concept = 'us-gaap:OperatingIncomeLoss' then period_type end)
        ) as period_type,
        coalesce(
            max(case when concept = 'us-gaap:Revenues' then period_start_date end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax' then period_start_date end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerIncludingAssessedTax' then period_start_date end),
            max(case when concept = 'us-gaap:OperatingIncomeLoss' then period_start_date end)
        ) as period_start_date,
        coalesce(
            max(case when concept = 'us-gaap:Revenues' then period_end_date end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax' then period_end_date end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerIncludingAssessedTax' then period_end_date end),
            max(case when concept = 'us-gaap:OperatingIncomeLoss' then period_end_date end)
        ) as period_end_date,
        coalesce(
            max(case when concept = 'us-gaap:Revenues' then period_months end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax' then period_months end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerIncludingAssessedTax' then period_months end),
            max(case when concept = 'us-gaap:OperatingIncomeLoss' then period_months end)
        ) as period_months,
        coalesce(
            max(case when concept = 'us-gaap:Revenues' then fiscal_quarter_number end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax' then fiscal_quarter_number end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerIncludingAssessedTax' then fiscal_quarter_number end),
            max(case when concept = 'us-gaap:OperatingIncomeLoss' then fiscal_quarter_number end)
        ) as fiscal_quarter_number,
        coalesce(
            max(case when concept = 'us-gaap:Revenues' then ingested_at end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax' then ingested_at end),
            max(case when concept = 'us-gaap:RevenueFromContractWithCustomerIncludingAssessedTax' then ingested_at end),
            max(case when concept = 'us-gaap:OperatingIncomeLoss' then ingested_at end)
        ) as ingested_at

    from components
    group by cik, fiscal_year, fiscal_period, fiscal_year_end
),

{# -- Unpivot: one row per margin calculation where inputs are present -- #}
derived as (
    select *, gross_profit / revenue as derived_value,
        'artemis:GrossMargin' as derived_concept,
        'GrossMargin' as derived_concept_name,
        'Gross Margin' as derived_label,
        'Gross Margin' as derived_terse_label
    from pivoted
    where gross_profit is not null and revenue is not null and revenue != 0

    union all

    select *, operating_income / revenue as derived_value,
        'artemis:OperatingMargin' as derived_concept,
        'OperatingMargin' as derived_concept_name,
        'Operating Margin' as derived_label,
        'Operating Margin' as derived_terse_label
    from pivoted
    where operating_income is not null and revenue is not null and revenue != 0

    union all

    select *, net_income / revenue as derived_value,
        'artemis:NetMargin' as derived_concept,
        'NetMargin' as derived_concept_name,
        'Net Margin' as derived_label,
        'Net Margin' as derived_terse_label
    from pivoted
    where net_income is not null and revenue is not null and revenue != 0

    union all

    select *, operating_income + depreciation_and_amortization as derived_value,
        'artemis:EBITDA' as derived_concept,
        'EBITDA' as derived_concept_name,
        'EBITDA' as derived_label,
        'EBITDA' as derived_terse_label
    from pivoted
    where operating_income is not null
      and depreciation_and_amortization is not null and depreciation_and_amortization > 0

    union all

    select *, (operating_income + depreciation_and_amortization) / revenue as derived_value,
        'artemis:EBITDAMargin' as derived_concept,
        'EBITDAMargin' as derived_concept_name,
        'EBITDA Margin' as derived_label,
        'EBITDA Margin' as derived_terse_label
    from pivoted
    where operating_income is not null
      and depreciation_and_amortization is not null and depreciation_and_amortization > 0
      and revenue is not null and revenue != 0

    union all

    select *, ocf - capex as derived_value,
        'artemis:FCF' as derived_concept,
        'FCF' as derived_concept_name,
        'Free Cash Flow' as derived_label,
        'Free Cash Flow' as derived_terse_label
    from pivoted
    where ocf is not null
      and capex is not null and capex >= 0

    union all

    select *, (ocf - capex) / revenue as derived_value,
        'artemis:FCFMargin' as derived_concept,
        'FCFMargin' as derived_concept_name,
        'FCF Margin' as derived_label,
        'FCF Margin' as derived_terse_label
    from pivoted
    where ocf is not null
      and capex is not null and capex >= 0
      and revenue is not null and revenue != 0
),

final as (
    select
        md5(
            coalesce(cast(cik as varchar), '') || '|'
            || coalesce(derived_concept, '') || '|'
            || coalesce(cast(fiscal_year as varchar), '') || '|'
            || coalesce(fiscal_period, '') || '|'
            || 'undimensioned' || '|'
            || coalesce(fiscal_year_end, '')
        ) as unique_id,

        'DERIVED:CALC' as accession_number,
        cik,
        ticker,
        company_name,
        'DERIVED_CALC' as form_type,
        null::date as filing_date,
        null::date as report_date,
        fiscal_year_end,
        null::varchar as primary_document_url,

        derived_concept as concept,
        derived_concept as reference_tree_concept,
        derived_concept_name as concept_name,
        derived_label as label,
        derived_terse_label as terse_label,
        cast(derived_value as varchar) as value,
        derived_value as numeric_value,
        case when derived_concept in ('artemis:EBITDA', 'artemis:FCF') then 'USD' else 'pure' end as unit_ref,
        null::varchar as decimals,
        true as is_numeric,
        false as is_nil,

        period_type,
        period_start_date,
        period_end_date,
        null::date as period_instant,
        period_months,
        fiscal_year,
        fiscal_quarter_number,
        fiscal_period,
        case when derived_concept in ('artemis:EBITDA', 'artemis:FCF') then 'USD' else null end::varchar as currency,

        null::variant as dimensions,
        'undimensioned' as dimension_key,
        null::varchar as derivation_class,
        null::varchar as html_anchor_id,
        null::integer as source_line,
        null::varchar as source_file,
        ingested_at,
        false as is_unstable,

        'derived_calc' as source

    from derived
)

select * from final
