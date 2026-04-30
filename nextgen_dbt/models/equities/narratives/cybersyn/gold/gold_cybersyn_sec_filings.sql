{{
    config(
        materialized="view",
        database="GOLD",
        schema="CYBERSYN",
        tags=["nextgen_equities"],
        snowflake_warehouse='EQUITIES_XS'
    )
}}

/*
    GOLD layer: Cybersyn SEC Filing Sections

    Production-grade view over Silver layer.
    Provides clean schema contract for downstream RAG consumption.

    This model follows the unified RAG narratives schema for filings.

    Source: silver_cybersyn_sec_filings
*/

select
    -- Primary Keys
    unique_id,
    parent_source_id,
    cik,

    -- Context
    source_type,
    fiscal_period,
    event_date,

    -- Attribution (The "Unified" Columns)
    attribution_role,
    attribution_name,
    context_tag,

    -- The Content
    text_chunk,
    chunk_sequence,

    -- Vectors
    embedding_vector,

    -- Additional metadata (Cybersyn specific)
    form_type,
    item_number,
    item_title,
    fiscal_year,

    -- Metadata
    source_system,
    ingested_at,
    updated_at

from {{ ref('silver_cybersyn_sec_filings') }}
