{{
    config(
        materialized="incremental",
        unique_key=["tree_node_id"],
        incremental_strategy="merge",
        cluster_by=["accession_number"],
        database="SILVER",
        snowflake_warehouse="EQUITIES_XS",
        schema="SEC_EDGAR",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

{#
    Silver layer: Presentation Tree

    Recursive parent→child tree walk from stg_presentation, producing
    globally-sorted, depth-annotated nodes for each financial statement
    in each filing. Structural backbone for statement reconstruction.

    Logic:
      1. Filter to Statement-category roles with classified statement_type
      2. Resolve XBRL priority conflicts (highest priority arc wins)
      3. Identify root containers (parents that are never children, excluding *Table)
      4. Recursive CTE: walk root children downward, building sort_path and depth
      5. Flag Abstract concepts as section headers

    Grain: one row per (accession_number, role_uri, concept, parent_concept)
    Source: ref('stg_presentation')
#}

with presentation as (
    select
        accession_number,
        role_uri,
        child_concept,
        parent_concept,
        presentation_order,
        preferred_label_role,
        priority,
        category,
        statement_type,
        statement_description,
        ingested_at
    from {{ ref('stg_presentation') }}
    {% if is_incremental() %}
    where ingested_at > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
        from {{ this }}
    )
    {% endif %}
),

{# Filter to statement roles with classified type, resolve priority conflicts #}
statements as (
    select *
    from presentation
    where category = 'Statement'
      and statement_type is not null
    qualify row_number() over (
        partition by accession_number, role_uri, parent_concept, child_concept
        order by priority desc
    ) = 1
),

{# Line item roots: the *LineItems or top-level *Abstract container
   that holds the actual statement line items. In standard filings this is
   a child of *Table (e.g., StatementLineItems under StatementTable).
   We find it by looking for children of *Table parents, preferring
   *LineItems over *Abstract. If no *Table parent exists, fall back to
   the structural root (parent that is never a child). #}
line_item_roots as (
    select
        accession_number,
        role_uri,
        child_concept as root_concept,
        presentation_order as root_order
    from statements
    where parent_concept ilike '%Table'
      and child_concept not ilike '%Axis'
      and child_concept not ilike '%Domain'
      and child_concept not ilike '%Member'
    qualify row_number() over (
        partition by accession_number, role_uri
        order by
            case when child_concept ilike '%LineItems' then 0 else 1 end,
            presentation_order
    ) = 1
),

{# Fallback roots: for roles with no *Table parent (rare).
   Parents that are never children, excluding *Table. #}
fallback_roots as (
    select
        p.accession_number,
        p.role_uri,
        p.parent_concept as root_concept,
        min(p.presentation_order) as root_order
    from statements p
    where not exists (
        select 1 from statements c
        where c.accession_number = p.accession_number
          and c.role_uri = p.role_uri
          and c.child_concept = p.parent_concept
    )
    and p.parent_concept not ilike '%Table'
    and not exists (
        select 1 from line_item_roots lr
        where lr.accession_number = p.accession_number
          and lr.role_uri = p.role_uri
    )
    group by 1, 2, 3
),

roots as (
    select * from line_item_roots
    union all
    select * from fallback_roots
),

{# Role-level statement metadata (one row per accession_number + role_uri) #}
role_meta as (
    select
        accession_number,
        role_uri,
        any_value(statement_type) as statement_type,
        any_value(statement_description) as statement_description,
        max(ingested_at) as ingested_at
    from statements
    group by accession_number, role_uri
),

{# Recursive tree walk #}
tree as (
    {# Anchor: direct children of root containers (depth = 0) #}
    select
        s.accession_number,
        s.role_uri,
        s.child_concept as concept,
        s.parent_concept,
        s.presentation_order,
        s.preferred_label_role,
        0 as depth,
        lpad(r.root_order::varchar, 3, '0')
            || '.' || lpad(s.presentation_order::varchar, 3, '0') as sort_path
    from statements s
    inner join roots r
        on s.accession_number = r.accession_number
        and s.role_uri = r.role_uri
        and s.parent_concept = r.root_concept

    union all

    {# Recurse: children of current level #}
    select
        child.accession_number,
        child.role_uri,
        child.child_concept,
        child.parent_concept,
        child.presentation_order,
        child.preferred_label_role,
        parent.depth + 1,
        parent.sort_path || '.' || lpad(child.presentation_order::varchar, 3, '0')
    from statements child
    inner join tree parent
        on child.accession_number = parent.accession_number
        and child.role_uri = parent.role_uri
        and child.parent_concept = parent.concept
    where parent.depth < 20
)

select
    md5(
        coalesce(t.accession_number, '') || '|'
        || coalesce(t.role_uri, '') || '|'
        || coalesce(t.concept, '') || '|'
        || coalesce(t.parent_concept, '')
    ) as tree_node_id,
    t.accession_number,
    t.role_uri,
    rm.statement_type,
    rm.statement_description,
    t.concept,
    t.parent_concept,
    t.depth,
    t.sort_path,
    t.concept ilike '%Abstract' as is_abstract,
    t.presentation_order,
    t.preferred_label_role,
    rm.ingested_at
from tree t
inner join role_meta rm
    on t.accession_number = rm.accession_number
    and t.role_uri = rm.role_uri
{# Diamond dedup: some filers repeat a subtree under multiple parents
   (e.g., AssetsAbstract under both StatementLineItems and L+SE for the
   A=L+E balancing equation). Keep the shallowest path so each line item
   appears once per statement. #}
qualify row_number() over (
    partition by t.accession_number, t.role_uri, t.concept, t.parent_concept
    order by t.depth asc, t.sort_path asc
) = 1
