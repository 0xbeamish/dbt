{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "event_date"],
        database="GOLD",
        schema="EQUITIES"
    )
}}

/*
    Unified RAG Narratives - Transcripts + SEC Filings

    This model unifies qualitative data from multiple sources for RAG/LLM consumption:
    - Capital IQ earnings call transcripts
    - Cybersyn SEC filing sections

    Schema designed for RAG use cases:
    - unique_id: Unique hash for each text chunk
    - parent_source_id: Filing accession # or Event ID
    - cik: Links to company dimension
    - source_type: TRANSCRIPT or FILING
    - fiscal_period: 2024-Q4 format for temporal alignment
    - event_date: Filing date or call date
    - attribution_role: CEO, CFO, ANALYST (transcripts) or MANAGEMENT (filings)
    - attribution_name: Person name or Item title
    - context_tag: PRESENTATION, QA_SESSION (transcripts) or RISK_FACTORS, MDA (filings)
    - text_chunk: The actual text content
    - summary_blob: Pre-generated summary (to be populated by LLM)
    - chunk_sequence: Order within source document
    - embedding_vector: Vector embedding (to be populated by embedding model)

    Usage:
    - RAG retrieval: Filter by context_tag, fiscal_period, or cik
    - Sentiment analysis: Compare management vs analyst language
    - Risk monitoring: Track changes in RISK_FACTORS over time
    - Earnings analysis: Align transcript QA with MD&A disclosures
*/

with transcripts as (
    select
        unique_id,
        parent_source_id,
        cik,
        source_type,
        fiscal_period,
        event_date,
        attribution_role,
        attribution_name,
        context_tag,
        text_chunk,
        summary_blob,
        chunk_sequence,
        embedding_vector,
        source_system,
        ingested_at,
        updated_at
    from {{ ref('gold_capiq_transcripts') }}
    {% if is_incremental() %}
    where event_date >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

filings as (
    select
        unique_id,
        parent_source_id,
        cik,
        source_type,
        fiscal_period,
        event_date,
        attribution_role,
        attribution_name,
        context_tag,
        text_chunk,
        summary_blob,
        chunk_sequence,
        embedding_vector,
        source_system,
        ingested_at,
        updated_at
    from {{ ref('gold_cybersyn_sec_filings') }}
    {% if is_incremental() %}
    where event_date >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

unified as (
    select * from transcripts
    union all
    select * from filings
)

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
    summary_blob,
    chunk_sequence,

    -- Vectors
    embedding_vector,

    -- Metadata
    source_system,
    ingested_at,
    updated_at

from unified

{% if is_incremental() %}
where unique_id not in (
    select unique_id from {{ this }}
)
{% endif %}
