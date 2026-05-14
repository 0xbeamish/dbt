{{
    config(
        materialized="incremental",
        unique_key=["structure_id"],
        incremental_strategy="merge",
        cluster_by=["accession_number"],
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="SEC_EDGAR",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

{#
    Gold layer: Enriched Definition Linkbase Tree

    Enriches the silver_definitions_tree structural walk with human-readable
    labels and role descriptions. One row per (accession_number, role_uri,
    hypercube_concept, axis_concept, member_concept).

    Consumers join here for disclosure context instead of walking the
    definition chain themselves.

    Source: ref('silver_definitions_tree'),
            source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_labels'),
            source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_statement_roles')
#}

{% if is_incremental() %}
{% set trigger_threshold %}
    (select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
     from {{ this }})
{% endset %}
{% endif %}

with tree as (
    select *
    from {{ ref('silver_definitions_tree') }}
    {% if is_incremental() %}
    where accession_number in (
        select distinct accession_number
        from {{ ref('silver_definitions_tree') }}
        where ingested_at > {{ trigger_threshold }}
    )
    {% endif %}
),

labels as (
    select
        accession_number,
        concept_qname,
        label_text
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_labels') }}
    where language = 'en-US'
    {% if is_incremental() %}
    and accession_number in (select distinct accession_number from tree)
    {% endif %}
    qualify row_number() over (
        partition by accession_number, concept_qname
        order by
            case when label_role ilike '%/role/label' then 0 else 1 end,
            label_role
    ) = 1
),

statement_roles as (
    select
        accession_number,
        role_uri,
        description as role_description
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_statement_roles') }}
    {% if is_incremental() %}
    where accession_number in (select distinct accession_number from tree)
    {% endif %}
    {# -- Source can have duplicate (accession_number, role_uri) rows for some
         filings (observed in Workiva/Donnelley-prepared FedEx 10-Ks). Without
         this dedup, the LEFT JOIN below fans out tree rows that match multiple
         identical role descriptions, violating the unique_key on structure_id. -- #}
    qualify row_number() over (
        partition by accession_number, role_uri
        order by description nulls last
    ) = 1
),

final as (
    select
        t.structure_id,
        t.accession_number,
        t.role_uri,
        sr.role_description,
        t.table_concept,
        t.hypercube_concept,
        lbl_hc.label_text as hypercube_label,
        t.axis_concept,
        lbl_axis.label_text as axis_label,
        t.axis_order,
        t.domain_concept,
        t.member_concept,
        lbl_member.label_text as member_label,
        t.member_parent_concept,
        t.member_order,
        t.member_depth,
        t.ingested_at

    from tree t
    left join statement_roles sr
        on t.accession_number = sr.accession_number
        and t.role_uri = sr.role_uri
    left join labels lbl_hc
        on t.accession_number = lbl_hc.accession_number
        and t.hypercube_concept = lbl_hc.concept_qname
    left join labels lbl_axis
        on t.accession_number = lbl_axis.accession_number
        and t.axis_concept = lbl_axis.concept_qname
    left join labels lbl_member
        on t.accession_number = lbl_member.accession_number
        and t.member_concept = lbl_member.concept_qname
    qualify row_number() over (partition by t.structure_id order by t.ingested_at desc) = 1
)

select * from final
