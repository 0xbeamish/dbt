{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik"],
        database="SILVER",
        snowflake_warehouse="EQUITIES_XS",
        schema="SEC_EDGAR",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

{#
    Silver derivation layer: Q4 EPS from net income and weighted average shares

    Derives Q4 EPS where not directly reported:
      - EarningsPerShareBasic = NetIncomeLoss / WeightedAverageNumberOfSharesOutstandingBasic
      - EarningsPerShareDiluted = NetIncomeLoss / WeightedAverageNumberOfDilutedSharesOutstanding

    Only produces Q4 rows where EPS is missing and both inputs are available.

    Incremental strategy:
      - Trigger: 3-day window identifies groups with new Q4 data
      - Components: unbounded lookup fetches all EPS concepts (US-GAAP + IFRS) for triggered groups
      - Full refresh: scans all Q4 data from silver_facts_q4_ytd

    Source: ref('silver_facts_q4_ytd')
#}

with base as (
    select *
    from {{ ref('silver_facts_q4_ytd') }}
    where concept in (
          'us-gaap:NetIncomeLoss',
          'us-gaap:WeightedAverageNumberOfSharesOutstandingBasic',
          'us-gaap:WeightedAverageNumberOfDilutedSharesOutstanding',
          'us-gaap:EarningsPerShareBasic',
          'us-gaap:EarningsPerShareDiluted',
          'ifrs-full:ProfitLossAttributableToOwnersOfParent',
          'ifrs-full:WeightedAverageShares',
          'ifrs-full:AdjustedWeightedAverageShares',
          'ifrs-full:BasicEarningsLossPerShare',
          'ifrs-full:DilutedEarningsLossPerShare'
      )
      and (fiscal_period = 'Q4'
           or concept in ('us-gaap:EarningsPerShareBasic', 'us-gaap:EarningsPerShareDiluted',
                          'ifrs-full:BasicEarningsLossPerShare', 'ifrs-full:DilutedEarningsLossPerShare'))
),

{% if is_incremental() %}
triggered_groups as (
    select distinct
        cik,
        fiscal_year,
        dimension_key,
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
        and b.dimension_key = g.dimension_key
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
        dimension_key,

        coalesce(
            max(case when concept = 'us-gaap:NetIncomeLoss' then numeric_value end),
            max(case when concept = 'ifrs-full:ProfitLossAttributableToOwnersOfParent' then numeric_value end)
        ) as net_income_loss,
        coalesce(
            max(case when concept = 'us-gaap:WeightedAverageNumberOfSharesOutstandingBasic' then numeric_value end),
            max(case when concept = 'ifrs-full:WeightedAverageShares' then numeric_value end)
        ) as waso_basic,
        coalesce(
            max(case when concept = 'us-gaap:WeightedAverageNumberOfDilutedSharesOutstanding' then numeric_value end),
            max(case when concept = 'ifrs-full:AdjustedWeightedAverageShares' then numeric_value end)
        ) as waso_diluted,
        {# -- Existence checks: detect any Q4 EPS row including xsi:nil facts (numeric_value is NULL for nil) -- #}
        coalesce(
            max(case when concept = 'us-gaap:EarningsPerShareBasic' and fiscal_period = 'Q4' then 1 end),
            max(case when concept = 'ifrs-full:BasicEarningsLossPerShare' and fiscal_period = 'Q4' then 1 end)
        ) as eps_basic_exists,
        coalesce(
            max(case when concept = 'us-gaap:EarningsPerShareDiluted' and fiscal_period = 'Q4' then 1 end),
            max(case when concept = 'ifrs-full:DilutedEarningsLossPerShare' and fiscal_period = 'Q4' then 1 end)
        ) as eps_diluted_exists,

        {# -- Labels and decimals from any reported EPS row (Q1/Q2/Q3/FY) -- #}
        coalesce(
            max(case when concept = 'us-gaap:EarningsPerShareBasic' then label end),
            max(case when concept = 'ifrs-full:BasicEarningsLossPerShare' then label end)
        ) as eps_basic_label,
        coalesce(
            max(case when concept = 'us-gaap:EarningsPerShareBasic' then terse_label end),
            max(case when concept = 'ifrs-full:BasicEarningsLossPerShare' then terse_label end)
        ) as eps_basic_terse_label,
        coalesce(
            max(case when concept = 'us-gaap:EarningsPerShareBasic' then decimals end),
            max(case when concept = 'ifrs-full:BasicEarningsLossPerShare' then decimals end)
        ) as eps_basic_decimals,
        coalesce(
            max(case when concept = 'us-gaap:EarningsPerShareDiluted' then label end),
            max(case when concept = 'ifrs-full:DilutedEarningsLossPerShare' then label end)
        ) as eps_diluted_label,
        coalesce(
            max(case when concept = 'us-gaap:EarningsPerShareDiluted' then terse_label end),
            max(case when concept = 'ifrs-full:DilutedEarningsLossPerShare' then terse_label end)
        ) as eps_diluted_terse_label,
        coalesce(
            max(case when concept = 'us-gaap:EarningsPerShareDiluted' then decimals end),
            max(case when concept = 'ifrs-full:DilutedEarningsLossPerShare' then decimals end)
        ) as eps_diluted_decimals,

        {# -- Metadata from net income row (IFRS: ProfitLossAttributableToOwnersOfParent fallback) -- #}
        coalesce(
            max(case when concept = 'us-gaap:NetIncomeLoss' then ticker end),
            max(case when concept = 'ifrs-full:ProfitLossAttributableToOwnersOfParent' then ticker end)
        ) as ticker,
        coalesce(
            max(case when concept = 'us-gaap:NetIncomeLoss' then company_name end),
            max(case when concept = 'ifrs-full:ProfitLossAttributableToOwnersOfParent' then company_name end)
        ) as company_name,
        coalesce(
            max(case when concept = 'us-gaap:NetIncomeLoss' then fiscal_year_end end),
            max(case when concept = 'ifrs-full:ProfitLossAttributableToOwnersOfParent' then fiscal_year_end end)
        ) as fiscal_year_end,
        coalesce(
            max(case when concept = 'us-gaap:NetIncomeLoss' then period_type end),
            max(case when concept = 'ifrs-full:ProfitLossAttributableToOwnersOfParent' then period_type end)
        ) as period_type,
        coalesce(
            max(case when concept = 'us-gaap:NetIncomeLoss' then period_start_date end),
            max(case when concept = 'ifrs-full:ProfitLossAttributableToOwnersOfParent' then period_start_date end)
        ) as period_start_date,
        coalesce(
            max(case when concept = 'us-gaap:NetIncomeLoss' then period_end_date end),
            max(case when concept = 'ifrs-full:ProfitLossAttributableToOwnersOfParent' then period_end_date end)
        ) as period_end_date,
        coalesce(
            max(case when concept = 'us-gaap:NetIncomeLoss' then period_instant end),
            max(case when concept = 'ifrs-full:ProfitLossAttributableToOwnersOfParent' then period_instant end)
        ) as period_instant,
        coalesce(
            max(case when concept = 'us-gaap:NetIncomeLoss' then period_months end),
            max(case when concept = 'ifrs-full:ProfitLossAttributableToOwnersOfParent' then period_months end)
        ) as period_months,
        coalesce(
            max(case when concept = 'us-gaap:NetIncomeLoss' then fiscal_quarter_number end),
            max(case when concept = 'ifrs-full:ProfitLossAttributableToOwnersOfParent' then fiscal_quarter_number end)
        ) as fiscal_quarter_number,
        coalesce(
            max(case when concept = 'us-gaap:NetIncomeLoss' then dimensions end),
            max(case when concept = 'ifrs-full:ProfitLossAttributableToOwnersOfParent' then dimensions end)
        ) as dimensions,
        coalesce(
            max(case when concept = 'us-gaap:NetIncomeLoss' then ingested_at end),
            max(case when concept = 'ifrs-full:ProfitLossAttributableToOwnersOfParent' then ingested_at end)
        ) as ingested_at

    from components
    group by cik, fiscal_year, dimension_key, fiscal_year_end
),

{# -- Derived EPS uses us-gaap concept names even for IFRS-sourced inputs.
     This is intentional normalization — gold layer joins on concept name,
     and we want one EPS row per period regardless of taxonomy. -- #}
derive_eps_basic as (
    select *,
        net_income_loss / waso_basic as derived_value,
        'us-gaap:EarningsPerShareBasic' as derived_concept,
        'EarningsPerShareBasic' as derived_concept_name,
        eps_basic_label as derived_label,
        eps_basic_terse_label as derived_terse_label,
        eps_basic_decimals as derived_decimals
    from pivoted
    where eps_basic_exists is null
      and net_income_loss is not null
      and waso_basic is not null
      and waso_basic != 0
),

derive_eps_diluted as (
    select *,
        net_income_loss / waso_diluted as derived_value,
        'us-gaap:EarningsPerShareDiluted' as derived_concept,
        'EarningsPerShareDiluted' as derived_concept_name,
        eps_diluted_label as derived_label,
        eps_diluted_terse_label as derived_terse_label,
        eps_diluted_decimals as derived_decimals
    from pivoted
    where eps_diluted_exists is null
      and net_income_loss is not null
      and waso_diluted is not null
      and waso_diluted != 0
),

unioned as (
    select * from derive_eps_basic
    union all
    select * from derive_eps_diluted
),

final as (
    select
        md5(
            coalesce(cast(cik as varchar), '') || '|'
            || coalesce(derived_concept, '') || '|'
            || coalesce(cast(fiscal_year as varchar), '') || '|'
            || 'Q4' || '|'
            || 'USD' || '|'
            || coalesce(dimension_key, '') || '|'
            || coalesce(fiscal_year_end, '') || '|'
            || 'income_statement'
        ) as unique_id,

        'DERIVED:EPS' as accession_number,
        cik,
        ticker,
        company_name,
        'DERIVED_EPS' as form_type,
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
        derived_value as display_value,
        'usdPerShare' as unit_ref,
        derived_decimals as decimals,
        true as is_numeric,
        false as is_nil,

        period_type,
        period_start_date,
        period_end_date,
        period_instant,
        period_months,
        fiscal_year,
        fiscal_quarter_number,
        'Q4' as fiscal_period,
        'USD' as currency,

        dimensions,
        dimension_key,
        'eps' as derivation_class,
        null::varchar as html_anchor_id,
        null::integer as source_line,
        null::varchar as source_file,
        null::varchar as preferred_label_role,
        'income_statement' as statement_type,
        ingested_at,
        false as is_unstable,
        'derived_eps' as source

    from unioned
)

select * from final
