{{
    config(
        materialized="view",
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

/*
    GOLD layer: SEC EDGAR XBRL Hypercube Structure

    Resolves the full definition linkbase chain to expose what dimensional
    tables, axes, and members exist per filing. Enables frontend discovery
    of available dimensional breakdowns.

    Chain: table_concept --(all/notAll)--> hypercube
           --(hypercube-dimension)--> axis
           --(dimension-domain)--> domain
           --(domain-member)--> member

    Source: DLT_LANDING.raw_sec_xbrl_filings (definition_relationships,
            filing_metadata, labels, statement_roles)
*/

with filing_metadata as (
    select
        fm.accession_number,
        fm.cik,
        fm.ticker,
        fm.company_name,
        fm.form_type,
        try_cast(fm.filing_date as date) as filing_date
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_filing_metadata') }} fm
    where fm.form_type in (
        '10-K', '10-K/A', '20-F', '20-F/A',
        '10-Q', '10-Q/A'
    )
),

{# Step 1: table_concept → hypercube (all/notAll arcroles) #}
table_to_hypercube as (
    select
        accession_number,
        role_uri,
        from_concept as table_concept,
        to_concept as hypercube_concept,
        relationship_type as link_type,
        is_closed
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_definition_relationships') }}
    where relationship_type in ('all', 'notAll')
),

{# Step 2: hypercube → axis #}
hypercube_to_axis as (
    select
        accession_number,
        role_uri,
        from_concept as hypercube_concept,
        to_concept as axis_concept,
        "ORDER" as axis_order
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_definition_relationships') }}
    where relationship_type = 'hypercube-dimension'
),

{# Step 3: axis → domain #}
axis_to_domain as (
    select
        accession_number,
        role_uri,
        from_concept as axis_concept,
        to_concept as domain_concept
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_definition_relationships') }}
    where relationship_type = 'dimension-domain'
),

{# Step 4: axis → default member #}
axis_defaults as (
    select
        accession_number,
        role_uri,
        from_concept as axis_concept,
        to_concept as default_member_concept
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_definition_relationships') }}
    where relationship_type = 'dimension-default'
),

{# Step 5: domain → members (hierarchical with depth) #}
domain_members as (
    select
        accession_number,
        role_uri,
        from_concept as member_parent_concept,
        to_concept as member_concept,
        "ORDER" as member_order,
        depth as member_depth
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_definition_relationships') }}
    where relationship_type = 'domain-member'
),

{# Human-readable labels (standard label role, en-US) #}
labels as (
    select
        accession_number,
        concept_qname,
        label_text
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_labels') }}
    where language = 'en-US'
    qualify row_number() over (
        partition by accession_number, concept_qname
        order by
            case when label_role ilike '%/role/label' then 0 else 1 end,
            label_role
    ) = 1
),

{# Statement roles with category #}
statement_roles as (
    select
        accession_number,
        role_uri,
        description as role_description,
        category as role_category
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_statement_roles') }}
),

hypercube_structure as (
    select
        md5(
            th.accession_number || '|' || th.role_uri || '|'
            || th.table_concept || '|' || th.hypercube_concept || '|'
            || ha.axis_concept || '|' || coalesce(dm.member_concept, ad.domain_concept, '')
        ) as structure_id,

        fm.cik,
        fm.ticker,
        fm.company_name,
        fm.form_type,
        fm.filing_date,
        th.accession_number,
        th.role_uri,
        sr.role_description,
        sr.role_category,

        {# Table & Hypercube #}
        th.table_concept,
        lbl_table.label_text as table_label,
        th.hypercube_concept,
        lbl_hc.label_text as hypercube_label,
        th.link_type,
        th.is_closed,

        {# Axis #}
        ha.axis_concept,
        lbl_axis.label_text as axis_label,
        ha.axis_order,

        {# Domain #}
        ad.domain_concept,
        lbl_domain.label_text as domain_label,

        {# Default member #}
        adf.default_member_concept,

        {# Member #}
        dm.member_concept,
        lbl_member.label_text as member_label,
        dm.member_order,
        dm.member_depth,
        dm.member_parent_concept

    from table_to_hypercube th
    inner join filing_metadata fm
        on th.accession_number = fm.accession_number
    inner join hypercube_to_axis ha
        on th.accession_number = ha.accession_number
        and th.role_uri = ha.role_uri
        and th.hypercube_concept = ha.hypercube_concept
    left join axis_to_domain ad
        on ha.accession_number = ad.accession_number
        and ha.role_uri = ad.role_uri
        and ha.axis_concept = ad.axis_concept
    left join axis_defaults adf
        on ha.accession_number = adf.accession_number
        and ha.role_uri = adf.role_uri
        and ha.axis_concept = adf.axis_concept
    left join domain_members dm
        on ad.accession_number = dm.accession_number
        and ad.role_uri = dm.role_uri
        and ad.domain_concept = dm.member_parent_concept
    left join statement_roles sr
        on th.accession_number = sr.accession_number
        and th.role_uri = sr.role_uri
    {# Label lookups #}
    left join labels lbl_table
        on th.accession_number = lbl_table.accession_number
        and th.table_concept = lbl_table.concept_qname
    left join labels lbl_hc
        on th.accession_number = lbl_hc.accession_number
        and th.hypercube_concept = lbl_hc.concept_qname
    left join labels lbl_axis
        on ha.accession_number = lbl_axis.accession_number
        and ha.axis_concept = lbl_axis.concept_qname
    left join labels lbl_domain
        on ad.accession_number = lbl_domain.accession_number
        and ad.domain_concept = lbl_domain.concept_qname
    left join labels lbl_member
        on dm.accession_number = lbl_member.accession_number
        and dm.member_concept = lbl_member.concept_qname
)

select * from hypercube_structure
