{{
    config(
        materialized='table',
        cluster_by=['cik', 'event_date'],
        database='SILVER',
        schema='QUARTR',
        tags=['nextgen_equities'],
        snowflake_warehouse='EQUITIES_XS'
    )
}}

{#
    SILVER layer: Quartr Earnings Call Transcripts

    Joins:
    - chunks: one row per paragraph (text_chunk + speaker_index)
    - speaker_map: per-speaker attribution + qa_starts_at_paragraph
    - transcripts: event_id, file_url, transcript_type_id
    - events: fiscal_year/period, title, date, type_id
    - dim_quartr_company: quartr_company_id → cik

    Filters: earnings-shape event types only (event_type_id whitelist OR
    headline pattern match), and chunks must have non-null/non-whitespace
    text. Mirrors capiq silver's unified RAG schema contract.
#}

with chunks as (
    select * from {{ source('QUARTR_LANDING', 'RAW_QUARTR_TRANSCRIPT_CHUNKS') }}
    where text_chunk is not null
      and trim(text_chunk) != ''
),

speaker_map as (
    select * from {{ source('QUARTR_LANDING', 'RAW_QUARTR_TRANSCRIPT_SPEAKER_MAP') }}
),

transcripts as (
    select
        id as transcript_id,
        event_id,
        file_url,
        type_id as transcript_type_id
    from {{ source('QUARTR_SHARE', 'TRANSCRIPTS') }}
),

events as (
    select
        id as event_id,
        company_id as quartr_company_id,
        type_id as event_type_id,
        title as event_title,
        date as event_datetime,
        fiscal_year,
        fiscal_period
    from {{ source('QUARTR_SHARE', 'EVENTS') }}
),

earnings_events as (
    select * from events
    where event_type_id in (
        25,   -- Earnings call
        26,   -- Q1
        27,   -- Q2
        28,   -- Q3
        29,   -- Q4
        35,   -- H1
        36,   -- H2
        202,  -- Trading update (UK/EU quarterly equivalent — LSEG, ASML, etc.)
        1,    -- Capital Markets Day
        2,    -- CMD
        31,   -- Investor Day
        33,   -- Analyst Day
        287   -- Pre-close/silent call
    )
       or event_title ilike '%Earnings Call%'
       or event_title ilike '%Conference Call%'
       or event_title ilike '%Investor Day%'
       or event_title ilike '%Analyst Day%'
       or event_title ilike '%Trading Update%'
),

dim_company as (
    select * from {{ ref('dim_quartr_company') }}
),

joined as (
    select
        c.transcript_id,
        c.chunk_sequence,
        c.event_id,
        e.quartr_company_id,
        t.transcript_type_id,
        c.speaker_index,
        c.text_chunk,
        c.start_seconds,
        c.end_seconds,
        c.source_file_url,
        c.ingested_at as raw_ingested_at,
        sm.speaker_name,
        sm.speaker_role,
        sm.speaker_affiliation,
        sm.qa_starts_at_paragraph,
        sm.source as speaker_source,
        sm.context_tag_source,
        e.event_title,
        e.event_datetime,
        e.fiscal_year,
        e.fiscal_period,
        e.event_type_id,
        dc.cik,
        dc.ticker,
        dc.artemis_company_name
    from chunks c
    inner join transcripts t on c.transcript_id = t.transcript_id
    inner join earnings_events e on t.event_id = e.event_id
    inner join dim_company dc on e.quartr_company_id = dc.quartr_company_id
    left join speaker_map sm
        on c.transcript_id = sm.transcript_id
       and c.speaker_index = sm.speaker_index
    where dc.cik is not null
),

transformed as (
    select
        md5(concat_ws('|',
            cast(transcript_id as varchar),
            cast(chunk_sequence as varchar)
        )) as unique_id,
        cast(transcript_id as varchar) as parent_source_id,
        cik,
        ticker,

        'TRANSCRIPT' as source_type,
        case
            when fiscal_period is not null and fiscal_year is not null
            then cast(fiscal_year as varchar) || '-' || fiscal_period
            else null
        end as fiscal_period,
        date(event_datetime) as event_date,

        coalesce(speaker_role, 'OTHER') as attribution_role,
        coalesce(speaker_name, 'Speaker ' || cast(speaker_index as varchar)) as attribution_name,
        case
            when qa_starts_at_paragraph is null then 'PRESENTATION'
            when chunk_sequence < qa_starts_at_paragraph then 'PRESENTATION'
            else 'QA_SESSION'
        end as context_tag,

        text_chunk,
        chunk_sequence,

        null::array as embedding_vector,

        quartr_company_id,
        transcript_id,
        transcript_type_id,
        speaker_index,
        speaker_affiliation,
        event_title,
        event_type_id,
        start_seconds,
        end_seconds,
        coalesce(speaker_source, 'unmapped') as speaker_source,
        coalesce(context_tag_source, 'unmapped') as context_tag_source,

        'quartr' as source_system,
        raw_ingested_at::timestamp_ltz as ingested_at,
        current_timestamp()::timestamp_ltz as updated_at

    from joined
)

select * from transformed
