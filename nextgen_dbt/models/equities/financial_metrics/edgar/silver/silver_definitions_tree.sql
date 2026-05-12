{{
    config(
        materialized="incremental",
        unique_key=["structure_id"],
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
    Silver layer: Definition Linkbase Tree

    Walks the XBRL definition linkbase chain from stg_definitions to produce
    a denormalized hypercube structure. Three fixed hops (all → hypercube-dimension
    → dimension-domain) plus a recursive walk for domain→member to capture
    nested member hierarchies at any depth.

    Chain:
      table_concept --(all)--> hypercube_concept
      hypercube_concept --(hypercube-dimension)--> axis_concept
      axis_concept --(dimension-domain)--> domain_concept
      domain_concept --(domain-member)--> member_concept (recursive)

    Only 'all' hypercubes (excludes 'notAll' exclusion patterns).

    Grain: one row per (accession_number, role_uri, hypercube_concept,
           axis_concept, member_concept)
    Source: ref('stg_definitions')
#}

{% if is_incremental() %}
{% set trigger_threshold %}
    (select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
     from {{ this }})
{% endset %}
{% endif %}

with definitions as (
    select *
    from {{ ref('stg_definitions') }}
    {% if is_incremental() %}
    where ingested_at > {{ trigger_threshold }}
    {% endif %}
),

{# Step 1: table_concept → hypercube (all only) #}
table_to_hypercube as (
    select
        accession_number,
        role_uri,
        from_concept as table_concept,
        to_concept as hypercube_concept,
        ingested_at
    from definitions
    where relationship_type = 'all'
),

{# Step 2: hypercube → axis #}
hypercube_to_axis as (
    select
        accession_number,
        role_uri,
        from_concept as hypercube_concept,
        to_concept as axis_concept,
        definition_order as axis_order
    from definitions
    where relationship_type = 'hypercube-dimension'
),

{# Step 3: axis → domain #}
axis_to_domain as (
    select
        accession_number,
        role_uri,
        from_concept as axis_concept,
        to_concept as domain_concept
    from definitions
    where relationship_type = 'dimension-domain'
),

{# Step 4: domain → members (recursive to capture nested hierarchies) #}
domain_members_recursive as (
    {# Base case: direct children of the domain #}
    select
        accession_number,
        role_uri,
        from_concept as domain_concept,
        to_concept as member_concept,
        from_concept as parent_concept,
        definition_order as member_order,
        depth as member_depth
    from definitions
    where relationship_type = 'domain-member'
      and depth = 1

    union all

    {# Recursive case: children of members #}
    select
        d.accession_number,
        d.role_uri,
        r.domain_concept,
        d.to_concept as member_concept,
        d.from_concept as parent_concept,
        d.definition_order as member_order,
        d.depth as member_depth
    from definitions d
    inner join domain_members_recursive r
        on d.accession_number = r.accession_number
        and d.role_uri = r.role_uri
        and d.from_concept = r.member_concept
        and d.relationship_type = 'domain-member'
        and d.depth > 1
),

{# Join the 3 fixed hops + recursive members #}
joined as (
    select
        th.accession_number,
        th.role_uri,
        th.table_concept,
        th.hypercube_concept,
        ha.axis_concept,
        ha.axis_order,
        ad.domain_concept,
        dm.member_concept,
        dm.parent_concept as member_parent_concept,
        dm.member_order,
        dm.member_depth,
        th.ingested_at
    from table_to_hypercube th
    inner join hypercube_to_axis ha
        on th.accession_number = ha.accession_number
        and th.role_uri = ha.role_uri
        and th.hypercube_concept = ha.hypercube_concept
    inner join axis_to_domain ad
        on ha.accession_number = ad.accession_number
        and ha.role_uri = ad.role_uri
        and ha.axis_concept = ad.axis_concept
    inner join domain_members_recursive dm
        on ad.accession_number = dm.accession_number
        and ad.role_uri = dm.role_uri
        and ad.domain_concept = dm.domain_concept
),

final as (
    select
        md5(
            accession_number || '|'
            || role_uri || '|'
            || hypercube_concept || '|'
            || axis_concept || '|'
            || coalesce(member_concept, '')
        ) as structure_id,

        accession_number,
        role_uri,
        table_concept,
        hypercube_concept,
        axis_concept,
        axis_order,
        domain_concept,
        member_concept,
        member_parent_concept,
        member_order,
        member_depth,
        ingested_at

    from joined
)

select * from final
