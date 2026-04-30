{{
    config(
        materialized="view",
        database="GOLD",
        schema="CAPIQ",
        tags=["nextgen_equities"],
        snowflake_warehouse='EQUITIES_XS'
    )
}}

/*
    GOLD layer: S&P Global Capital IQ Earnings Call Transcripts

    Production-grade view over Silver layer.
    Provides clean schema contract for downstream RAG consumption.

    This model follows the unified RAG narratives schema for transcripts.

    Source: silver_capiq_transcripts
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

    -- Attribution (unified columns)
    attribution_role,
    attribution_name,
    context_tag,

    -- The Content
    text_chunk,
    chunk_sequence,

    -- Vectors
    embedding_vector,

    -- Additional metadata (Capital IQ specific)
    spglobal_company_id,
    transcript_id,
    transcript_component_id,
    event_headline,
    speaker_type_id,
    speaker_company,
    component_type_name,
    transcript_version,
    audio_length_sec,

    -- Metadata
    source_system,
    ingested_at,
    updated_at

from {{ ref('silver_capiq_transcripts') }}
