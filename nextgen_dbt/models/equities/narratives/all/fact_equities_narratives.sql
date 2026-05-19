{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES",
        snowflake_warehouse="EQUITIES_L",
        tags=["nextgen_equities", "ai_agent_enabled"]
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
        chunk_sequence,
        embedding_vector,
        source_system,
        ingested_at,
        updated_at
    from {{ ref('gold_capiq_transcripts') }}
    where fiscal_period is not null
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
        chunk_sequence,
        embedding_vector,
        source_system,
        ingested_at,
        updated_at
    from {{ ref('gold_cybersyn_sec_filings') }}
),

quartr_transcripts as (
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
        chunk_sequence,
        embedding_vector,
        source_system,
        ingested_at,
        updated_at
    from {{ ref('gold_quartr_transcripts') }}
    where fiscal_period is not null
),

unified as (
    select * from transcripts
    union all
    select * from filings
    union all
    select * from quartr_transcripts
),

-- Deduplicate rows with identical text chunks within the same company/period/source
deduped as (
    select *
    from unified
    qualify row_number() over (
        partition by source_system, cik, fiscal_period, context_tag, attribution_name, chunk_sequence, md5(coalesce(text_chunk, ''))
        order by ingested_at desc
    ) = 1
),

-- Cross-vendor transcript preference: when the same (cik, fiscal_period)
-- earnings call exists in both Quartr (human-edited inhouse, typeId=22 only)
-- and S&P Capital IQ, prefer Quartr because its speaker mapping is
-- ground-truth from the vendor. Capital IQ remains the fallback for any
-- (cik, fiscal_period) Quartr doesn't cover. Non-transcript rows (SEC
-- filings) pass through untouched.
preferred_source_per_event as (
    select
        cik,
        fiscal_period,
        source_system as chosen_source
    from deduped
    where source_type = 'TRANSCRIPT'
      and fiscal_period is not null
    qualify row_number() over (
        partition by cik, fiscal_period
        order by case source_system
                   when 'quartr'         then 1
                   when 'spglobal_capiq' then 2
                   else 3
                 end
    ) = 1
),

preferred_transcripts as (
    select d.*
    from deduped d
    inner join preferred_source_per_event p
      on d.cik = p.cik
     and d.fiscal_period = p.fiscal_period
     and d.source_system = p.chosen_source
    where d.source_type = 'TRANSCRIPT'
),

non_transcripts as (
    select *
    from deduped
    where source_type != 'TRANSCRIPT'
       or fiscal_period is null  -- transcripts without fiscal_period bypass dedup
),

final_unioned as (
    select * from preferred_transcripts
    union all
    select * from non_transcripts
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

    /*
    ===================================================================================
    SUMMARY_BLOB GENERATION (COMMENTED OUT - EXPENSIVE LLM CALL)
    ===================================================================================

    To enable LLM-generated summaries for improved BM25 search quality:
    1. Uncomment the CLAUDE_COMPLETE block below
    2. Comment out the NULL placeholder
    3. Run with a CIK filter first to test: dbt run --select fact_equities_narratives --vars '{"test_cik": "1679788"}'
    4. Estimated cost: ~$0.006 per chunk (~$3 per 500 chunks)

    The summary_blob improves retrieval by adding:
    - Keyword-dense summaries
    - Standardized topic tags
    - Financial synonyms for vocabulary bridging
    ===================================================================================
    */

    -- Placeholder when LLM generation is disabled
    NULL as summary_blob,

    /*
    -- Uncomment this block to enable LLM summary generation:
    PC_DBT_DB.PROD.CLAUDE_COMPLETE(
        '
## Context
You are extracting investment-relevant signals from financial documents for an agentic investment memo system that uses keyword-based retrieval (BM25). Your output must be optimized for full-text search.

## Task
Analyze this ' || COALESCE(context_tag, 'UNKNOWN') || ' excerpt from a ' || COALESCE(attribution_role, 'UNKNOWN') || ' and return a keyword-dense summary in the EXACT format below. No JSON, no markdown - just the plain text format shown.

## Output Format (follow exactly):
SUMMARY: [1-2 sentence summary of the chunks content - make it dense with relevant keywords]

TOPICS: [comma-separated from this list ONLY: revenue, margins, profitability, growth, guidance, earnings, cash flow, debt, capital allocation, buybacks, dividends, acquisitions, competition, market share, pricing, costs, supply chain, regulation, legal, management, strategy, product, customers, pipeline, outlook, risks, headwinds, tailwinds, macro, international, segments]

ENTITIES: [companies, products, people, regulations, or competitors mentioned - or "none" if none]

METRICS: [any numbers mentioned, normalized format - or "none" if none]
  Format as: metric_name value (context if available)
  Example: revenue $2.1B, gross margin 68%, NRR 127% (up from 121% YoY)

SENTIMENT: [bullish|bearish|neutral|mixed] - [brief 3-5 word rationale]

TIME_HORIZON: [historical|current|forward-looking|mixed] - this is the time horizon relevant to the content being discussed in the text chunk. the fiscal period is: ' || COALESCE(fiscal_period, 'UNKNOWN') || '

SYNONYMS: [key concepts with alternative search terms, separated by |]
  Format as: concept1: alt1, alt2 | concept2: alt1, alt2
  Example: revenue: sales, top-line, bookings | margins: profitability, spread, gross profit

## Rules
- Output ONLY the format above, nothing else
- Every field must be present, use "none" or "N/A" for empty fields
- TOPICS must only use terms from the provided list
- SYNONYMS should include 2-4 alternatives for each key concept (this helps search!)
- If the text has no investment value (filler, pleasantries, procedural), use:
  SUMMARY: Non-substantive content - [brief description]
  TOPICS: none
  ENTITIES: none
  METRICS: none
  SENTIMENT: neutral - no investment signal
  TIME_HORIZON: current
  SYNONYMS: none

Text to analyze:
' || LEFT(COALESCE(text_chunk, ''), 8000)
    ) as summary_blob,
    */

    chunk_sequence,

    -- Vectors
    embedding_vector,

    -- Metadata
    source_system,
    ingested_at,
    updated_at

from final_unioned
