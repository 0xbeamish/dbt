{{
    config(
        materialized="incremental",
        unique_key=["definition_id"],
        incremental_strategy="merge",
        cluster_by=["accession_number"],
        database="BRONZE",
        snowflake_warehouse="EQUITIES_XS",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

{#
    Staging layer: SEC EDGAR XBRL Definition Linkbase

    Stages definition relationships (hypercube, dimension, domain, member chains).
    One row per (accession_number, role_uri, from_concept, to_concept, relationship_type).
    Standalone building block — not joined to facts or presentation at this layer.

    Note: depth is populated only for domain-member rows (NULL otherwise).
          is_closed is populated only for all/notAll rows (NULL otherwise).

    Sources: DLT_LANDING.raw_sec_xbrl_filings
             (definition_relationships, filing_metadata)
#}

with filing_metadata as (
    select
        fm.accession_number,
        fm.extraction_timestamp
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_filing_metadata') }} fm
    {% if is_incremental() %}
    where fm.extraction_timestamp > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
        from {{ this }}
    )
    {% endif %}
),

definitions as (
    select
        dr.accession_number,
        dr.role_uri,
        dr.from_concept,
        dr.to_concept,
        dr.relationship_type,
        dr."ORDER" as definition_order,
        dr.priority,
        dr.depth,
        dr.is_closed
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_definition_relationships') }} dr
    {% if is_incremental() %}
    where dr.accession_number in (select accession_number from filing_metadata)
    {% endif %}
),

enriched as (
    select
        md5(
            coalesce(dr.accession_number, '') || '|'
            || coalesce(dr.role_uri, '') || '|'
            || coalesce(dr.from_concept, '') || '|'
            || coalesce(dr.to_concept, '') || '|'
            || coalesce(dr.relationship_type, '')
        ) as definition_id,

        dr.accession_number,
        dr.role_uri,
        dr.from_concept,
        dr.to_concept,
        dr.relationship_type,
        dr.definition_order,
        dr.priority,
        dr.depth,
        dr.is_closed,

        fm.extraction_timestamp as ingested_at

    from definitions dr
    inner join filing_metadata fm
        on dr.accession_number = fm.accession_number
)

select *
from enriched
qualify row_number() over (
    partition by accession_number, role_uri, from_concept, to_concept, relationship_type
    order by ingested_at desc
) = 1
