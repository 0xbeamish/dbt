{{
    config(
        materialized="incremental",
        unique_key=["ratio_id"],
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
    Fact: Equities Ratios

    API-facing model for financial ratios. Primary source is
    fact_equities_internal_financial_metrics (flattened xbrl_concept_dimensions),
    with silver_facts_final as fallback for unmapped rows.

    Concepts:
      - artemis:GrossMargin
      - artemis:OperatingMargin
      - artemis:NetMargin
      - artemis:EBITDAMargin
      - artemis:FCFMargin

    Excludes absolute values (EBITDA, FCF) — those are not ratios.

    Incremental: merge on ratio_id with 3-day trigger window on ingested_at.
    Grain: one row per (cik, fiscal_year, fiscal_period, concept)
    Source: ref('fact_equities_internal_financial_metrics'), ref('silver_facts_final')
*/

{% set ratio_concepts = [
    'artemis:GrossMargin',
    'artemis:OperatingMargin',
    'artemis:NetMargin',
    'artemis:EBITDAMargin',
    'artemis:FCFMargin'
] %}

{% if is_incremental() %}
{% set trigger_threshold %}
    (select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
     from {{ this }})
{% endset %}

with triggered_ifm_groups as (
    select distinct cik, fiscal_year, fiscal_period
    from {{ ref('fact_equities_internal_financial_metrics') }}
    where ingested_at > {{ trigger_threshold }}
),

triggered_sff_groups as (
    select distinct cik, fiscal_year, fiscal_period
    from {{ ref('silver_facts_final') }}
    where ingested_at > {{ trigger_threshold }}
      and concept in ({% for c in ratio_concepts %}'{{ c }}'{% if not loop.last %}, {% endif %}{% endfor %})
      and dimension_key = 'undimensioned'
),

triggered_groups as (
    select * from triggered_ifm_groups
    union
    select * from triggered_sff_groups
),

/* Primary: ratio concepts from IFM array */
primary_ratios as (
    select
        m.cik, m.ticker, m.company_name, m.fiscal_year, m.fiscal_period,
        elem.value:concept::varchar as concept,
        elem.value:label::varchar as label,
        elem.value:numeric_value::float as numeric_value,
        elem.value:unit_ref::varchar as unit_ref,
        elem.value:unit_ref::varchar as currency,
        m.period_start_date, m.period_end_date,
        m.source_system as source,
        m.filing_date,
        m.ingested_at
    from {{ ref('fact_equities_internal_financial_metrics') }} m
    inner join triggered_groups g
        on m.cik = g.cik and m.fiscal_year = g.fiscal_year and m.fiscal_period = g.fiscal_period,
    lateral flatten(input => m.xbrl_concept_dimensions) elem
    where m.xbrl_concept_dimensions is not null
      and elem.value:concept::varchar in ({% for c in ratio_concepts %}'{{ c }}'{% if not loop.last %}, {% endif %}{% endfor %})
      and (elem.value:dimension_key::varchar = 'undimensioned' or elem.value:dimension_key is null)
),

/* Fallback: silver_facts_final for rows not in primary */
fallback_ratios as (
    select
        f.cik, f.ticker, f.company_name, f.fiscal_year, f.fiscal_period,
        f.concept, f.label, f.numeric_value, f.unit_ref, f.currency,
        f.period_start_date, f.period_end_date,
        f.source, f.filing_date, f.ingested_at
    from {{ ref('silver_facts_final') }} f
    inner join triggered_groups g
        on f.cik = g.cik and f.fiscal_year = g.fiscal_year and f.fiscal_period = g.fiscal_period
    left join primary_ratios p
        on p.cik = f.cik and p.concept = f.concept
        and p.fiscal_year = f.fiscal_year and p.fiscal_period = f.fiscal_period
    where f.concept in ({% for c in ratio_concepts %}'{{ c }}'{% if not loop.last %}, {% endif %}{% endfor %})
      and f.dimension_key = 'undimensioned'
      and p.cik is null
),

source_data as (
    select * from primary_ratios
    union all
    select * from fallback_ratios
),

{% else %}
with primary_ratios as (
    select
        m.cik, m.ticker, m.company_name, m.fiscal_year, m.fiscal_period,
        elem.value:concept::varchar as concept,
        elem.value:label::varchar as label,
        elem.value:numeric_value::float as numeric_value,
        elem.value:unit_ref::varchar as unit_ref,
        elem.value:unit_ref::varchar as currency,
        m.period_start_date, m.period_end_date,
        m.source_system as source,
        m.filing_date,
        m.ingested_at
    from {{ ref('fact_equities_internal_financial_metrics') }} m,
    lateral flatten(input => m.xbrl_concept_dimensions) elem
    where m.xbrl_concept_dimensions is not null
      and elem.value:concept::varchar in ({% for c in ratio_concepts %}'{{ c }}'{% if not loop.last %}, {% endif %}{% endfor %})
      and (elem.value:dimension_key::varchar = 'undimensioned' or elem.value:dimension_key is null)
),

fallback_ratios as (
    select
        f.cik, f.ticker, f.company_name, f.fiscal_year, f.fiscal_period,
        f.concept, f.label, f.numeric_value, f.unit_ref, f.currency,
        f.period_start_date, f.period_end_date,
        f.source, f.filing_date, f.ingested_at
    from {{ ref('silver_facts_final') }} f
    left join primary_ratios p
        on p.cik = f.cik and p.concept = f.concept
        and p.fiscal_year = f.fiscal_year and p.fiscal_period = f.fiscal_period
    where f.concept in ({% for c in ratio_concepts %}'{{ c }}'{% if not loop.last %}, {% endif %}{% endfor %})
      and f.dimension_key = 'undimensioned'
      and p.cik is null
),

source_data as (
    select * from primary_ratios
    union all
    select * from fallback_ratios
),
{% endif %}

final as (
    select
        md5(
            coalesce(cast(cik as varchar), '') || '|'
            || coalesce(cast(fiscal_year as varchar), '') || '|'
            || coalesce(fiscal_period, '') || '|'
            || coalesce(concept, '')
        ) as ratio_id,

        cik,
        ticker,
        company_name,
        fiscal_year,
        fiscal_period,
        concept,
        label,
        numeric_value,
        unit_ref,
        period_start_date,
        period_end_date,
        source,
        ingested_at

    from source_data
    qualify row_number() over (
        partition by cik, fiscal_year, fiscal_period, concept
        order by
            case when currency = 'USD' then 0 else 1 end,
            filing_date desc
    ) = 1
)

select * from final
