{{
    config(
        materialized="incremental",
        unique_key=["definition_id"],
        incremental_strategy="merge",
        cluster_by=["accession_number"],
        database="BRONZE",
        snowflake_warehouse="EQUITIES_XS",
        schema="SEC_EDGAR",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

{#
    Staging layer: SEC EDGAR XBRL Definition Linkbase

    Stages definition relationships (hypercube, dimension, domain, member chains).
    One row per (accession_number, role_uri, from_concept, to_concept, relationship_type).
    Standalone building block — not joined to facts or presentation at this layer.

    Note: depth is populated only for domain-member rows (NULL otherwise).
          is_closed is populated only for all/notAll rows (NULL otherwise).

    Form-filter policy: intentionally NO form_type filter — linkbases describe
    filing structure for all filings (8-K/A, exhibits, proxies have definition
    trees too), and downstream silver_definitions_tree depends on the unfiltered
    set. Counterpart fact-producing models (stg_facts, dim_fiscal_periods) filter
    to canonical periodic reports. Don't "fix" this asymmetry without auditing
    silver consumers — silently dropping rows here would break the tree models.

    Sources: DLT_LANDING.raw_sec_xbrl_filings
             (definition_relationships, filing_metadata)
#}

with {{ edgar_linkbase_stage(
    raw_source_name='raw_sec_xbrl_definition_relationships',
    surrogate_key_name='definition_id',
    surrogate_key_columns=[
        'accession_number',
        'role_uri',
        'from_concept',
        'to_concept',
        'relationship_type'
    ],
    select_columns=[
        'r.accession_number',
        'r.role_uri',
        'r.from_concept',
        'r.to_concept',
        'r.relationship_type',
        'r."ORDER" as definition_order',
        'r.priority',
        'r.depth',
        'r.is_closed'
    ]
) }}

select *
from enriched
qualify row_number() over (
    partition by accession_number, role_uri, from_concept, to_concept, relationship_type
    order by ingested_at desc
) = 1
