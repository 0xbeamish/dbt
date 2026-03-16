{{
    config(
        materialized="incremental",
        unique_key=["ratio_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "fiscal_year"],
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="EQUITIES",
        tags=["nextgen_equities"]
    )
}}

/*
    Fact: Equities Ratios

    API-facing model for financial ratios. Filters silver_facts_final
    to the 5 Artemis-derived margin ratios for a dedicated ratios view.

    Concepts:
      - artemis:GrossMargin
      - artemis:OperatingMargin
      - artemis:NetMargin
      - artemis:EBITDAMargin
      - artemis:FCFMargin

    Excludes absolute values (EBITDA, FCF) — those are not ratios.

    Incremental: merge on ratio_id with 3-day trigger window on ingested_at.
    Grain: one row per (cik, fiscal_year, fiscal_period, concept)
    Source: ref('silver_facts_final')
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

with triggered_groups as (
    select distinct cik, fiscal_year, fiscal_period
    from {{ ref('silver_facts_final') }}
    where ingested_at > {{ trigger_threshold }}
      and concept in ({% for c in ratio_concepts %}'{{ c }}'{% if not loop.last %}, {% endif %}{% endfor %})
      and dimension_key = 'undimensioned'
),

source_data as (
    select f.*
    from {{ ref('silver_facts_final') }} f
    inner join triggered_groups g
        on f.cik = g.cik
        and f.fiscal_year = g.fiscal_year
        and f.fiscal_period = g.fiscal_period
    where f.concept in ({% for c in ratio_concepts %}'{{ c }}'{% if not loop.last %}, {% endif %}{% endfor %})
      and f.dimension_key = 'undimensioned'
),

{% else %}
with source_data as (
    select *
    from {{ ref('silver_facts_final') }}
    where concept in ({% for c in ratio_concepts %}'{{ c }}'{% if not loop.last %}, {% endif %}{% endfor %})
      and dimension_key = 'undimensioned'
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
