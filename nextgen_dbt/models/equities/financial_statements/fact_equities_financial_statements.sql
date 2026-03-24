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

/* Concept aliases: maps orphan concepts to their reference tree concept.
   reference_tree_class controls which tree class(es) each alias applies to.
   Dedup to one orphan per (cik, reference_concept) to prevent fan-out. */
concept_aliases as (
    select cik, orphan_concept, reference_concept, reference_tree_class
    from {{ source('EDGAR_SEEDS', 'EDGAR_SEED_CONCEPT_ALIASES') }}
    qualify row_number() over (
        partition by cik, reference_concept
        order by orphan_concept
    ) = 1
),

/* Dedup facts: one row per (cik, concept, fiscal_year, fiscal_period)
   to handle multi-currency edge cases. Prefer USD.
   Filters out nil facts (is_nil=TRUE with no value) so they don't block alias fallback. */
facts_deduped as (
    select *
    from all_facts
    where not is_nil
    qualify row_number() over (
        partition by cik, concept, fiscal_year, fiscal_period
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
            when t.row_type = 'line_item'
             and coalesce(f.numeric_value, f_alias.numeric_value) is null
            then 'line_item_missing'
            else t.row_type
        end as row_type,
        t.preferred_label_role,
        t.is_total,
        t.group_concept,

        case
            when t.preferred_label_role ilike '%negated%'
            then -1 * coalesce(f.numeric_value, f_alias.numeric_value)
            else coalesce(f.numeric_value, f_alias.numeric_value)
        end as numeric_value,
        coalesce(f.value, f_alias.value) as value,
        coalesce(f.unit_ref, f_alias.unit_ref) as unit_ref,
        coalesce(f.currency, f_alias.currency) as currency,
        coalesce(f.decimals, f_alias.decimals) as decimals,
        coalesce(f.period_start_date, f_alias.period_start_date) as period_start_date,
        coalesce(f.period_end_date, f_alias.period_end_date) as period_end_date,
        coalesce(f.period_instant, f_alias.period_instant) as period_instant,
        coalesce(f.source, f_alias.source) as source,
        coalesce(f.primary_document_url, f_alias.primary_document_url) as primary_document_url,
        coalesce(f.html_anchor_id, f_alias.html_anchor_id) as html_anchor_id,
        coalesce(f.source_file, f_alias.source_file) as source_file,
        coalesce(f.source_line, f_alias.source_line) as source_line,
        coalesce(f.filing_date, f_alias.filing_date) as filing_date,
        coalesce(f.report_date, f_alias.report_date) as report_date,
        coalesce(f.fiscal_year_end, f_alias.fiscal_year_end) as fiscal_year_end,

        ml.metric_key as artemis_metric,

        greatest(
            t.ingested_at,
            coalesce(f.ingested_at, f_alias.ingested_at, t.ingested_at)
        ) as ingested_at

    from tree t
    /* Direct concept match */
    left join facts_deduped f
        on t.cik = f.cik
        and t.concept = f.concept
        and t.fiscal_year = f.fiscal_year
        and t.fiscal_period = f.fiscal_period
    /* Alias fallback: only when direct match missed, filtered by tree_class */
    left join concept_aliases a
        on t.cik = a.cik
        and t.concept = a.reference_concept
        and f.concept is null
        and (a.reference_tree_class = t.tree_class or a.reference_tree_class = 'both')
    left join facts_deduped f_alias
        on t.cik = f_alias.cik
        and a.orphan_concept = f_alias.concept
        and t.fiscal_year = f_alias.fiscal_year
        and t.fiscal_period = f_alias.fiscal_period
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
