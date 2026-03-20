{{
    config(
        materialized="incremental",
        unique_key=["statement_row_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "fiscal_year"],
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"]
    )
}}

/*
    Fact: Equities Financial Statements

    API-facing model for rendered financial statements. Joins the
    gold_statement_tree scaffold to silver_facts_final to attach
    fact values to each line item.

    row_type refinement: tree's 'line_item' is overridden to
    'line_item_missing' when no matching fact exists.

    Incremental: merge on statement_row_id with 3-day trigger window
    on the newer of gold_statement_tree or silver_facts_final.

    Grain: one row per (cik, fiscal_year, fiscal_period, statement_type, concept, sort_path)
    Source: ref('gold_statement_tree'), ref('silver_facts_final')
*/

/* Identify triggered groups from BOTH sources */
{% if is_incremental() %}
{% set trigger_threshold %}
    (select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
     from {{ this }})
{% endset %}

with triggered_tree_groups as (
    select distinct cik, fiscal_year, fiscal_period
    from {{ ref('gold_statement_tree') }}
    where ingested_at > {{ trigger_threshold }}
),

triggered_fact_groups as (
    select distinct cik, fiscal_year, fiscal_period
    from {{ ref('silver_facts_final') }}
    where ingested_at > {{ trigger_threshold }}
      and dimension_key = 'undimensioned'
),

triggered_groups as (
    select * from triggered_tree_groups
    union
    select * from triggered_fact_groups
),

tree as (
    select t.*
    from {{ ref('gold_statement_tree') }} t
    inner join triggered_groups g
        on t.cik = g.cik
        and t.fiscal_year = g.fiscal_year
        and t.fiscal_period = g.fiscal_period
),

all_facts as (
    select f.*
    from {{ ref('silver_facts_final') }} f
    inner join triggered_groups g
        on f.cik = g.cik
        and f.fiscal_year = g.fiscal_year
        and f.fiscal_period = g.fiscal_period
    where f.dimension_key = 'undimensioned'
),

{% else %}
with tree as (
    select * from {{ ref('gold_statement_tree') }}
),

all_facts as (
    select *
    from {{ ref('silver_facts_final') }}
    where dimension_key = 'undimensioned'
),
{% endif %}

/* Dedup facts: one row per (cik, reference_tree_concept, fiscal_year, fiscal_period)
   to handle multi-currency edge cases and alias collisions. Prefer USD. */
facts_deduped as (
    select *
    from all_facts
    qualify row_number() over (
        partition by cik, reference_tree_concept, fiscal_year, fiscal_period
        order by
            case when currency = 'USD' then 0 else 1 end,
            filing_date desc
    ) = 1
),

/* Concept → artemis_metric via dim_equity_metric_mappings.
   Normalizes original_metric_name with to_snake_case so that both
   llm_universe_match (already snake) and label_normalization (mixed-case)
   entries produce a key matching our CamelCase-to-snake concept join.
   Qualify ensures 1:1 mapping per concept_snake to prevent row fan-out. */
metric_labels as (
    select
        {{ to_snake_case('original_metric_name') }} as concept_snake,
        metric_key
    from {{ ref('dim_equity_metric_mappings') }}
    where metric_key is not null
    group by 1, 2
    qualify row_number() over (
        partition by concept_snake
        order by count(*) desc
    ) = 1
),

joined as (
    select
        md5(
            coalesce(cast(t.cik as varchar), '') || '|'
            || coalesce(cast(t.fiscal_year as varchar), '') || '|'
            || coalesce(t.fiscal_period, '') || '|'
            || coalesce(t.statement_type, '') || '|'
            || coalesce(t.concept, '') || '|'
            || coalesce(t.xbrl_sort_path, '')
        ) as statement_row_id,

        t.cik,
        t.ticker,
        t.company_name,
        t.fiscal_year,
        t.fiscal_period,
        t.statement_type,
        t.statement_description,
        t.concept,
        t.label,
        t.terse_label,
        t.depth,
        t.sort_path,
        t.xbrl_sort_path,
        case
            when t.row_type = 'line_item' and f.numeric_value is null then 'line_item_missing'
            else t.row_type
        end as row_type,
        t.preferred_label_role,
        t.is_total,
        t.group_concept,

        f.numeric_value,
        f.value,
        f.unit_ref,
        f.currency,
        f.decimals,
        f.period_start_date,
        f.period_end_date,
        f.period_instant,
        f.source,
        f.primary_document_url,
        f.html_anchor_id,
        f.source_file,
        f.source_line,
        f.filing_date,
        f.report_date,

        ml.metric_key as artemis_metric,

        greatest(t.ingested_at, coalesce(f.ingested_at, t.ingested_at)) as ingested_at

    from tree t
    left join facts_deduped f
        on t.cik = f.cik
        and t.concept = f.reference_tree_concept
        and t.fiscal_year = f.fiscal_year
        and t.fiscal_period = f.fiscal_period
    left join metric_labels ml
        on lower(regexp_replace(
               regexp_replace(
                   regexp_replace(t.concept, '^[^:]+:', ''),
                   '([a-z0-9])([A-Z])', '\\1_\\2'
               ),
               '([A-Z]+)([A-Z][a-z])', '\\1_\\2'
           )) = ml.concept_snake
)

select * from joined
