{{
    config(
        materialized="incremental",
        unique_key=["breakdown_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "fiscal_year"],
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="EQUITIES",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

/*
    Fact: Equities Dimensional Breakdowns

    API-facing model for dimensional facts (revenue by segment, assets by
    geography, etc.). Primary source is fact_equities_internal_financial_metrics
    (flattened xbrl_concept_dimensions for dimensioned rows). Fallback to
    silver_facts_final for dimensioned rows not covered by IFM.

    - INNER JOIN to gold_definitions_tree for role/hypercube context
    - Dedup collapses multi-dimensional fan-out, preserves role-level separation
    - axis_category and metric_category for BE filtering

    Incremental: merge on breakdown_id with 3-day trigger window on ingested_at.
    Grain: one row per (cik, fiscal_year, fiscal_period, concept, dimension_axis,
           dimension_member, role_uri)
    Source: ref('fact_equities_internal_financial_metrics'),
            ref('silver_facts_final'),
            ref('gold_definitions_tree')
*/

{% if is_incremental() %}
{% set trigger_threshold %}
    (select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
     from {{ this }})
{% endset %}

with triggered_ifm_groups as (
    select distinct cik, fiscal_year, fiscal_period
    from {{ ref('fact_equities_internal_financial_metrics') }}
    where ingested_at > {{ trigger_threshold }}
      and source_system in ('sec_edgar', 'sec_8k')
),

triggered_sff_groups as (
    select distinct cik, fiscal_year, fiscal_period
    from {{ ref('silver_facts_final') }}
    where ingested_at > {{ trigger_threshold }}
      and dimension_key != 'undimensioned'
),

triggered_groups as (
    select * from triggered_ifm_groups
    union
    select * from triggered_sff_groups
),

/* Primary: dimensioned elements from IFM array */
primary_flattened as (
    select
        m.accession_number,
        m.cik,
        m.ticker,
        m.company_name,
        m.fiscal_year,
        m.fiscal_period,
        elem.value:concept::varchar as concept,
        elem.value:label::varchar as label,
        elem.value:numeric_value::float as numeric_value,
        elem.value:numeric_value::varchar as value,
        elem.value:unit_ref::varchar as unit_ref,
        elem.value:unit_ref::varchar as currency,
        elem.value:decimals::varchar as decimals,
        m.period_start_date,
        m.period_end_date,
        elem.value:period_instant::timestamp_tz as period_instant,
        m.filing_date,
        m.source_system as source,
        m.ingested_at,
        elem.value:dimension_key::varchar as dimension_key,
        dim.value:axis::varchar as dimension_axis,
        coalesce(dim.value:member::varchar, dim.value:value::varchar) as dimension_member,
        coalesce(dim.value:member_label::varchar, dim.value:value::varchar) as dimension_member_label
    from {{ ref('fact_equities_internal_financial_metrics') }} m
    inner join triggered_groups g
        on m.cik = g.cik and m.fiscal_year = g.fiscal_year and m.fiscal_period = g.fiscal_period,
    lateral flatten(input => m.xbrl_concept_dimensions) elem,
    lateral flatten(input => elem.value:dimensions) dim
    where m.source_system in ('sec_edgar', 'sec_8k')
      and m.xbrl_concept_dimensions is not null
      and elem.value:dimension_key::varchar != 'undimensioned'
      and elem.value:dimensions is not null
      and array_size(elem.value:dimensions) > 0
),

/* Fallback: silver_facts_final for dimensioned rows not in primary */
fallback_flattened as (
    select
        f.accession_number,
        f.cik,
        f.ticker,
        f.company_name,
        f.fiscal_year,
        f.fiscal_period,
        f.concept,
        f.label,
        f.numeric_value,
        f.value,
        f.unit_ref,
        f.currency,
        f.decimals,
        f.period_start_date,
        f.period_end_date,
        f.period_instant,
        f.filing_date,
        f.source,
        f.ingested_at,
        f.dimension_key,
        d.value:axis::varchar as dimension_axis,
        coalesce(d.value:member::varchar, d.value:value::varchar) as dimension_member,
        coalesce(d.value:member_label::varchar, d.value:value::varchar) as dimension_member_label
    from {{ ref('silver_facts_final') }} f
    inner join triggered_groups g
        on f.cik = g.cik and f.fiscal_year = g.fiscal_year and f.fiscal_period = g.fiscal_period
    cross join lateral flatten(input => f.dimensions) d
    left join primary_flattened p
        on f.cik = p.cik
        and f.concept = p.concept
        and f.fiscal_year = p.fiscal_year
        and f.fiscal_period = p.fiscal_period
        and f.dimension_key = p.dimension_key
    where f.dimension_key != 'undimensioned'
      and p.cik is null
),

flattened as (
    select * from primary_flattened
    union all
    select * from fallback_flattened
),

{% else %}
with primary_flattened as (
    select
        m.accession_number,
        m.cik,
        m.ticker,
        m.company_name,
        m.fiscal_year,
        m.fiscal_period,
        elem.value:concept::varchar as concept,
        elem.value:label::varchar as label,
        elem.value:numeric_value::float as numeric_value,
        elem.value:numeric_value::varchar as value,
        elem.value:unit_ref::varchar as unit_ref,
        elem.value:unit_ref::varchar as currency,
        elem.value:decimals::varchar as decimals,
        m.period_start_date,
        m.period_end_date,
        elem.value:period_instant::timestamp_tz as period_instant,
        m.filing_date,
        m.source_system as source,
        m.ingested_at,
        elem.value:dimension_key::varchar as dimension_key,
        dim.value:axis::varchar as dimension_axis,
        coalesce(dim.value:member::varchar, dim.value:value::varchar) as dimension_member,
        coalesce(dim.value:member_label::varchar, dim.value:value::varchar) as dimension_member_label
    from {{ ref('fact_equities_internal_financial_metrics') }} m,
    lateral flatten(input => m.xbrl_concept_dimensions) elem,
    lateral flatten(input => elem.value:dimensions) dim
    where m.source_system in ('sec_edgar', 'sec_8k')
      and m.xbrl_concept_dimensions is not null
      and elem.value:dimension_key::varchar != 'undimensioned'
      and elem.value:dimensions is not null
      and array_size(elem.value:dimensions) > 0
),

fallback_flattened as (
    select
        f.accession_number,
        f.cik,
        f.ticker,
        f.company_name,
        f.fiscal_year,
        f.fiscal_period,
        f.concept,
        f.label,
        f.numeric_value,
        f.value,
        f.unit_ref,
        f.currency,
        f.decimals,
        f.period_start_date,
        f.period_end_date,
        f.period_instant,
        f.filing_date,
        f.source,
        f.ingested_at,
        f.dimension_key,
        d.value:axis::varchar as dimension_axis,
        coalesce(d.value:member::varchar, d.value:value::varchar) as dimension_member,
        coalesce(d.value:member_label::varchar, d.value:value::varchar) as dimension_member_label
    from {{ ref('silver_facts_final') }} f
    cross join lateral flatten(input => f.dimensions) d
    left join primary_flattened p
        on f.cik = p.cik
        and f.concept = p.concept
        and f.fiscal_year = p.fiscal_year
        and f.fiscal_period = p.fiscal_period
        and f.dimension_key = p.dimension_key
    where f.dimension_key != 'undimensioned'
      and p.cik is null
),

flattened as (
    select * from primary_flattened
    union all
    select * from fallback_flattened
),
{% endif %}

joined as (
    select
        fl.*,
        dt.role_uri,
        dt.role_description,
        dt.hypercube_concept,
        dt.axis_label as dimension_axis_label
    from flattened fl
    inner join {{ ref('gold_definitions_tree') }} dt
        on fl.accession_number = dt.accession_number
        and fl.dimension_axis = dt.axis_concept
        and fl.dimension_member = dt.member_concept
),

deduped as (
    select *
    from joined
    qualify row_number() over (
        partition by cik, fiscal_year, fiscal_period, concept,
                     dimension_axis, dimension_member,
                     role_uri
        order by filing_date desc
    ) = 1
),

final as (
    select
        md5(
            coalesce(cast(cik as varchar), '') || '|'
            || coalesce(cast(fiscal_year as varchar), '') || '|'
            || coalesce(fiscal_period, '') || '|'
            || coalesce(concept, '') || '|'
            || coalesce(dimension_axis, '') || '|'
            || coalesce(dimension_member, '') || '|'
            || coalesce(role_uri, '')
        ) as breakdown_id,

        cik,
        ticker,
        company_name,
        fiscal_year,
        fiscal_period,
        concept,
        label,
        dimension_axis,
        dimension_axis_label,
        dimension_member,
        dimension_member_label,
        role_uri,
        role_description,
        hypercube_concept,

        case dimension_axis
            when 'us-gaap:StatementBusinessSegmentsAxis' then 'segment'
            when 'srt:StatementGeographicalAxis' then 'geography'
            when 'srt:ProductOrServiceAxis' then 'product'
            when 'srt:MajorCustomersAxis' then 'customer'
            when 'srt:ConsolidationItemsAxis' then 'consolidation'
            else null
        end as axis_category,

        case
            when concept in (
                'us-gaap:Revenues',
                'us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax',
                'us-gaap:RevenueFromContractWithCustomerIncludingAssessedTax'
            ) then 'revenue'
            when concept = 'us-gaap:OperatingIncomeLoss' then 'operating_income'
            when concept = 'us-gaap:NetIncomeLoss' then 'net_income'
            when concept = 'us-gaap:GrossProfit' then 'gross_profit'
            when concept in ('us-gaap:CostOfRevenue', 'us-gaap:CostOfGoodsAndServicesSold')
                then 'cost_of_revenue'
            when concept = 'us-gaap:Assets' then 'assets'
            else null
        end as metric_category,

        numeric_value,
        value,
        unit_ref,
        currency,
        decimals,
        period_start_date,
        period_end_date,
        period_instant,
        filing_date,
        source,
        ingested_at

    from deduped
)

select * from final
