{{
    config(
        materialized="incremental",
        unique_key=["statement_row_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "fiscal_year"],
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="EQUITIES",
        tags=["nextgen_equities_weekly", "ai_agent_enabled"],
        group="nextgen_equities_weekly"
    )
}}

/*
    Fact: Equities Financial Statements

    API-facing model for rendered financial statements. Joins the
    gold_statement_tree scaffold to a unified fact pool to attach
    fact values to each line item.

    Unified fact pool:
      - Primary: mapped concepts from fact_equities_internal_financial_metrics
        (LATERAL FLATTEN of xbrl_concept_dimensions array)
      - Fallback: unmapped concepts from silver_facts_final (anti-join on
        cik, concept, fiscal_year, fiscal_period)

    Fact join is split by period_type:
      - Duration facts: joined on (cik, concept, fiscal_year, fiscal_period)
      - Instant facts: joined on (cik, concept, period_instant) using period
        boundaries from duration facts. preferred_label_role determines which
        instant to match: periodStartLabel → period_start_date,
        all others → period_end_date + 1 day.

    row_type refinement: tree's 'line_item' is overridden to
    'line_item_missing' when no matching fact exists.

    Incremental: merge on statement_row_id with 3-day trigger window
    on the newer of gold_statement_tree, internal_financial_metrics,
    or silver_facts_final.

    Grain: one row per (cik, fiscal_year, fiscal_period, statement_type, concept, sort_path)
    Source: ref('gold_statement_tree'),
            ref('fact_equities_internal_financial_metrics'),
            ref('silver_facts_final')
*/

/* ── Identify triggered groups from ALL sources ── */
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

triggered_ifm_groups as (
    select distinct cik, fiscal_year, fiscal_period
    from {{ ref('fact_equities_internal_financial_metrics') }}
    where ingested_at > {{ trigger_threshold }}
      and source_system in ('sec_edgar', 'sec_8k')
),

triggered_sff_groups as (
    select distinct cik, fiscal_year, fiscal_period
    from {{ ref('silver_facts_final') }}
    where ingested_at > {{ trigger_threshold }}
      and dimension_key = 'undimensioned'
),

triggered_groups as (
    select * from triggered_tree_groups
    union
    select * from triggered_ifm_groups
    union
    select * from triggered_sff_groups
),

tree as (
    select t.*
    from {{ ref('gold_statement_tree') }} t
    inner join triggered_groups g
        on t.cik = g.cik
        and t.fiscal_year = g.fiscal_year
        and t.fiscal_period = g.fiscal_period
),

/* Primary: mapped concepts from internal_financial_metrics (FLATTEN array) */
primary_facts as (
    select
        m.cik,
        m.ticker,
        m.company_name,
        m.fiscal_year,
        m.fiscal_period,
        elem.value:concept::varchar as concept,
        elem.value:label::varchar as label,
        elem.value:numeric_value::float as numeric_value,
        elem.value:display_value::float as display_value,
        elem.value:numeric_value::varchar as value,
        elem.value:unit_ref::varchar as unit_ref,
        elem.value:unit_ref::varchar as currency,
        case when elem.value:period_instant is not null then 'instant' else 'duration' end as period_type,
        elem.value:period_instant::timestamp_tz as period_instant,
        elem.value:decimals::varchar as decimals,
        elem.value:dimension_key::varchar as dimension_key,
        coalesce(elem.value:statement_type::varchar, m.statement_type) as statement_type,
        false as is_nil,
        m.source_system as source,
        m.filing_date,
        m.report_date,
        m.primary_document_url,
        m.html_anchor_id,
        m.source_line,
        null::varchar as source_file,
        null::varchar as fiscal_year_end,
        m.ingested_at,
        m.accession_number,
        m.period_start_date,
        m.period_end_date
    from {{ ref('fact_equities_internal_financial_metrics') }} m
    inner join triggered_groups g
        on m.cik = g.cik
        and m.fiscal_year = g.fiscal_year
        and m.fiscal_period = g.fiscal_period,
    lateral flatten(input => m.xbrl_concept_dimensions) elem
    where m.source_system in ('sec_edgar', 'sec_8k')
      and m.xbrl_concept_dimensions is not null
      and (elem.value:dimension_key::varchar = 'undimensioned' or elem.value:dimension_key is null)
      and not coalesce(elem.value:is_nil::boolean, false)
),

/* Fallback: unmapped concepts from silver_facts_final */
fallback_facts as (
    select
        f.cik, f.ticker, f.company_name, f.fiscal_year, f.fiscal_period,
        f.concept, f.label, f.numeric_value, f.display_value, f.value,
        f.unit_ref, f.currency, f.period_type, f.period_instant, f.decimals,
        f.dimension_key, f.statement_type, f.is_nil,
        f.source, f.filing_date, f.report_date,
        f.primary_document_url, f.html_anchor_id, f.source_line,
        f.source_file, f.fiscal_year_end,
        f.ingested_at, f.accession_number, f.period_start_date, f.period_end_date
    from {{ ref('silver_facts_final') }} f
    inner join triggered_groups g
        on f.cik = g.cik
        and f.fiscal_year = g.fiscal_year
        and f.fiscal_period = g.fiscal_period
    left join primary_facts p
        on p.cik = f.cik
        and p.concept = f.concept
        and p.fiscal_year = f.fiscal_year
        and p.fiscal_period = f.fiscal_period
        and (f.period_type = 'duration'
             or p.period_instant = f.period_instant)
    where f.dimension_key = 'undimensioned'
      and not f.is_nil
      and p.cik is null
),

all_facts as (
    select * from primary_facts
    union all
    select * from fallback_facts
),

{% else %}
with tree as (
    select * from {{ ref('gold_statement_tree') }}
),

/* Primary: mapped concepts from internal_financial_metrics (FLATTEN array) */
primary_facts as (
    select
        m.cik,
        m.ticker,
        m.company_name,
        m.fiscal_year,
        m.fiscal_period,
        elem.value:concept::varchar as concept,
        elem.value:label::varchar as label,
        elem.value:numeric_value::float as numeric_value,
        elem.value:display_value::float as display_value,
        elem.value:numeric_value::varchar as value,
        elem.value:unit_ref::varchar as unit_ref,
        elem.value:unit_ref::varchar as currency,
        case when elem.value:period_instant is not null then 'instant' else 'duration' end as period_type,
        elem.value:period_instant::timestamp_tz as period_instant,
        elem.value:decimals::varchar as decimals,
        elem.value:dimension_key::varchar as dimension_key,
        coalesce(elem.value:statement_type::varchar, m.statement_type) as statement_type,
        false as is_nil,
        m.source_system as source,
        m.filing_date,
        m.report_date,
        m.primary_document_url,
        m.html_anchor_id,
        m.source_line,
        null::varchar as source_file,
        null::varchar as fiscal_year_end,
        m.ingested_at,
        m.accession_number,
        m.period_start_date,
        m.period_end_date
    from {{ ref('fact_equities_internal_financial_metrics') }} m,
    lateral flatten(input => m.xbrl_concept_dimensions) elem
    where m.source_system in ('sec_edgar', 'sec_8k')
      and m.xbrl_concept_dimensions is not null
      and (elem.value:dimension_key::varchar = 'undimensioned' or elem.value:dimension_key is null)
      and not coalesce(elem.value:is_nil::boolean, false)
),

/* Fallback: unmapped concepts from silver_facts_final */
fallback_facts as (
    select
        f.cik, f.ticker, f.company_name, f.fiscal_year, f.fiscal_period,
        f.concept, f.label, f.numeric_value, f.display_value, f.value,
        f.unit_ref, f.currency, f.period_type, f.period_instant, f.decimals,
        f.dimension_key, f.statement_type, f.is_nil,
        f.source, f.filing_date, f.report_date,
        f.primary_document_url, f.html_anchor_id, f.source_line,
        f.source_file, f.fiscal_year_end,
        f.ingested_at, f.accession_number, f.period_start_date, f.period_end_date
    from {{ ref('silver_facts_final') }} f
    left join primary_facts p
        on p.cik = f.cik
        and p.concept = f.concept
        and p.fiscal_year = f.fiscal_year
        and p.fiscal_period = f.fiscal_period
        and (f.period_type = 'duration'
             or p.period_instant = f.period_instant)
    where f.dimension_key = 'undimensioned'
      and not f.is_nil
      and p.cik is null
),

all_facts as (
    select * from primary_facts
    union all
    select * from fallback_facts
),
{% endif %}

/* ── Steps 2-3: dedup + join (copy-paste from main) ── */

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

/* Period boundaries: start/end dates from duration facts for instant alignment.
   Uses mode (most common date pair) rather than MIN/MAX to handle heterogeneous
   durations. period_end_instant adds +1 day to compensate for silver_facts_base
   adjusting duration period_end_date by -1 day while leaving period_instant
   unmodified. */
period_boundaries as (
    select
        cik, fiscal_year, fiscal_period,
        period_start_date::date as period_start_date,
        period_end_date::date as period_end_date,
        dateadd('day', 1, period_end_date)::date as period_end_instant
    from (
        select
            cik, fiscal_year, fiscal_period,
            period_start_date, period_end_date,
            count(*) as date_pair_count
        from all_facts
        where period_type = 'duration'
        group by cik, fiscal_year, fiscal_period, period_start_date, period_end_date
    )
    qualify row_number() over (
        partition by cik, fiscal_year, fiscal_period
        order by date_pair_count desc
    ) = 1
),

/* Instant facts: keyed by period_instant for cross-period alignment.
   Prefers reported over derived because derived_q4 facts have NULL filing_date
   which would otherwise sort first in DESC order, losing deep link traceability. */
instant_facts_deduped as (
    select *
    from all_facts
    where period_type = 'instant'
      and not is_nil
    qualify row_number() over (
        partition by cik, concept, period_instant::date, statement_type
        order by
            case when currency = 'USD' then 0 else 1 end,
            case when source = 'reported' then 0 else 1 end,
            filing_date desc nulls last
    ) = 1
),

/* Duration facts deduped: one row per (cik, concept, fiscal_year, fiscal_period).
   Prefer USD for multi-currency edge cases. */
facts_deduped as (
    select *
    from all_facts
    where period_type = 'duration'
      and not is_nil
    qualify row_number() over (
        partition by cik, concept, fiscal_year, fiscal_period, statement_type
        order by
            case when currency = 'USD' then 0 else 1 end,
            case when source = 'reported' then 0 else 1 end,
            filing_date desc nulls last
    ) = 1
),

/* Concept → artemis_metric via dim_equity_metric_mappings. */
unit_overrides as (
    select original_unit_ref, final_unit_ref
    from {{ ref('metric_unit_override_mapping_seed') }}
),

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
             and coalesce(f.numeric_value, fi.numeric_value, f_alias.numeric_value, fi_alias.numeric_value) is null
            then 'line_item_missing'
            else t.row_type
        end as row_type,
        t.preferred_label_role,
        t.is_total,
        t.group_concept,

        coalesce(f.numeric_value, fi.numeric_value, f_alias.numeric_value, fi_alias.numeric_value) as numeric_value,
        coalesce(f.display_value, fi.display_value, f_alias.display_value, fi_alias.display_value) as display_value,
        coalesce(f.value, fi.value, f_alias.value, fi_alias.value) as value,
        coalesce(
            uo.final_unit_ref,
            coalesce(f.unit_ref, fi.unit_ref, f_alias.unit_ref, fi_alias.unit_ref),
            'nominal'
        ) as unit_ref,
        coalesce(f.currency, fi.currency, f_alias.currency, fi_alias.currency) as currency,
        coalesce(f.decimals, fi.decimals, f_alias.decimals, fi_alias.decimals) as decimals,
        coalesce(f.period_start_date, fi.period_start_date, f_alias.period_start_date, fi_alias.period_start_date) as period_start_date,
        coalesce(f.period_end_date, fi.period_end_date, f_alias.period_end_date, fi_alias.period_end_date) as period_end_date,
        coalesce(f.period_instant, fi.period_instant, f_alias.period_instant, fi_alias.period_instant) as period_instant,
        coalesce(f.source, fi.source, f_alias.source, fi_alias.source) as source,
        coalesce(f.primary_document_url, fi.primary_document_url, f_alias.primary_document_url, fi_alias.primary_document_url) as primary_document_url,
        coalesce(f.html_anchor_id, fi.html_anchor_id, f_alias.html_anchor_id, fi_alias.html_anchor_id) as html_anchor_id,
        coalesce(f.source_file, fi.source_file, f_alias.source_file, fi_alias.source_file) as source_file,
        coalesce(f.source_line, fi.source_line, f_alias.source_line, fi_alias.source_line) as source_line,
        coalesce(f.filing_date, fi.filing_date, f_alias.filing_date, fi_alias.filing_date) as filing_date,
        coalesce(f.report_date, fi.report_date, f_alias.report_date, fi_alias.report_date) as report_date,
        coalesce(f.fiscal_year_end, fi.fiscal_year_end, f_alias.fiscal_year_end, fi_alias.fiscal_year_end) as fiscal_year_end,

        ml.metric_key as artemis_metric,

        greatest(
            t.ingested_at,
            coalesce(f.ingested_at, fi.ingested_at, f_alias.ingested_at, fi_alias.ingested_at, t.ingested_at)
        ) as ingested_at

    from tree t

    /* Duration fact — direct concept match */
    left join facts_deduped f
        on t.cik = f.cik
        and t.concept = f.concept
        and t.fiscal_year = f.fiscal_year
        and t.fiscal_period = f.fiscal_period
        and t.statement_type = f.statement_type

    /* Period boundaries for instant fact alignment */
    left join period_boundaries pb
        on t.cik = pb.cik
        and t.fiscal_year = pb.fiscal_year
        and t.fiscal_period = pb.fiscal_period

    /* Instant fact — direct concept match via period_instant.
       periodStartLabel → beginning balance (period_instant = period_start_date).
       All others → ending balance (period_instant = period_end_date + 1 day).
       Cast to DATE to avoid TIMESTAMP_TZ vs DATE timezone mismatch. */
    left join instant_facts_deduped fi
        on t.cik = fi.cik
        and t.concept = fi.concept
        and fi.period_instant::date = case
            when t.preferred_label_role ilike '%periodStartLabel%'
            then pb.period_start_date
            else pb.period_end_instant
        end
        and t.statement_type = fi.statement_type

    /* Alias fallback: only when neither duration nor instant direct match found */
    left join concept_aliases a
        on t.cik = a.cik
        and t.concept = a.reference_concept
        and f.concept is null
        and fi.concept is null
        and (a.reference_tree_class = t.tree_class or a.reference_tree_class = 'both')

    /* Alias — duration path */
    left join facts_deduped f_alias
        on t.cik = f_alias.cik
        and a.orphan_concept = f_alias.concept
        and t.fiscal_year = f_alias.fiscal_year
        and t.fiscal_period = f_alias.fiscal_period
        and t.statement_type = f_alias.statement_type

    /* Alias — instant path */
    left join instant_facts_deduped fi_alias
        on t.cik = fi_alias.cik
        and a.orphan_concept = fi_alias.concept
        and fi_alias.period_instant::date = case
            when t.preferred_label_role ilike '%periodStartLabel%'
            then pb.period_start_date
            else pb.period_end_instant
        end
        and t.statement_type = fi_alias.statement_type

    left join unit_overrides uo
        on coalesce(f.unit_ref, fi.unit_ref, f_alias.unit_ref, fi_alias.unit_ref) = uo.original_unit_ref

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
