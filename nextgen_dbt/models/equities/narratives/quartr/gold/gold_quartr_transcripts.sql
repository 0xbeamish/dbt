{{
    config(
        materialized='view',
        database='GOLD',
        schema='QUARTR',
        tags=['nextgen_equities'],
        snowflake_warehouse='EQUITIES_XS'
    )
}}

{#
    GOLD layer: Quartr Earnings Call Transcripts.
    Production-grade view over silver_quartr_transcripts.
    Drop-in compatible with gold_capiq_transcripts on the unified RAG columns.
#}

select
    unique_id,
    parent_source_id,
    cik,
    ticker,

    source_type,
    fiscal_period,
    event_date,

    attribution_role,
    attribution_name,
    context_tag,

    text_chunk,
    chunk_sequence,

    embedding_vector,

    quartr_company_id,
    transcript_id,
    transcript_type_id,
    speaker_index,
    speaker_affiliation,
    event_title,
    event_type_id,
    start_seconds,
    end_seconds,
    speaker_source,
    context_tag_source,

    source_system,
    ingested_at,
    updated_at

from {{ ref('silver_quartr_transcripts') }}
