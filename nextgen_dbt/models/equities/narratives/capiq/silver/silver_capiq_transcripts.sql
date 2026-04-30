{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "event_date"],
        database="SILVER",
        schema="CAPIQ",
        tags=["nextgen_equities"],
        snowflake_warehouse='EQUITIES_XS'
    )
}}

/*
    SILVER layer: S&P Global Capital IQ Earnings Call Transcripts

    This model extracts and transforms transcript component data into a standardized
    schema for downstream RAG consumption.

    Transformations:
    - Join source tables (CIQEVENTPIT, CIQTRANSCRIPT, CIQTRANSCRIPTCOMPONENT)
    - Select best transcript version per event (Proofed > Edited > Spellchecked)
    - Enrich with reference data (company, speaker, component type)
    - Extract fiscal period from headline
    - Standardize column names for unified RAG schema
    - Filter to earnings calls and similar events

    Source: spglobal_trial.xpressfeed
*/

with ranked_transcripts as (
    -- Rank transcripts by quality (prefer highest quality version)
    select
        t.keydevid,
        t.transcriptid,
        t.transcriptcollectiontypeid,
        t.transcriptcreationdateutc,
        t.audiolengthsec,
        row_number() over (
            partition by t.keydevid
            order by
                case t.transcriptcollectiontypeid
                    when 1 then 1   -- Proofed Copy (best)
                    when 2 then 2   -- Edited Copy
                    when 8 then 3   -- Audited Copy
                    when 7 then 4   -- Spellchecked Copy
                    when 23 then 5  -- Translated English Transcript
                    else 99
                end,
                t.transcriptcreationdateutc desc
        ) as version_rank
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQTRANSCRIPT') }} t
),

best_transcripts as (
    select * from ranked_transcripts where version_rank = 1
),

source_data as (
    select
        -- Event info
        e.keydevid as event_id,
        e.headline as event_headline,
        e.announceddateutc as announced_date_utc,
        e.mostimportantdateutc as event_date_utc,

        -- Company link
        eo.objectid as company_id,

        -- Transcript metadata
        t.transcriptid as transcript_id,
        t.transcriptcollectiontypeid as transcript_collection_type_id,
        t.transcriptcreationdateutc as transcript_created_utc,
        t.audiolengthsec as audio_length_sec,

        -- Component info
        tc.transcriptcomponentid as transcript_component_id,
        tc.componentorder as component_order,
        tc.transcriptcomponenttypeid as component_type_id,
        tc.transcriptpersonid as speaker_id,
        tc.componenttext as component_text

    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQEVENTPIT') }} e

    -- Link to companies
    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQEVENTTOOBJECTTOEVENTTYPEPIT') }} eo
        on e.keydevid = eo.keydevid

    -- Link to best transcript version
    inner join best_transcripts t
        on e.keydevid = t.keydevid

    -- Get transcript components
    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQTRANSCRIPTCOMPONENT') }} tc
        on t.transcriptid = tc.transcriptid

    where (e.headline like '%Earnings Call%'
       or e.headline like '%Conference Call%'
       or e.headline like '%Investor Day%'
       or e.headline like '%Analyst Day%')
    {% if is_incremental() %}
      and t.transcriptcreationdateutc >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

-- Company info with CIK
companies as (
    select
        c.companyid,
        sym.symbolvalue as cik
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQCOMPANY') }} c
    left join {{ source('SPGLOBAL_XPRESSFEED', 'CIQSYMBOL') }} sym
        on c.companyid = sym.relatedcompanyid
        and sym.symboltypeid = 21  -- CIK
),

-- Transcript collection types
collection_types as (
    select
        transcriptcollectiontypeid,
        transcriptcollectiontypename
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQTRANSCRIPTCOLLECTIONTYPE') }}
),

-- Component types
component_types as (
    select
        transcriptcomponenttypeid,
        transcriptcomponenttypename
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQTRANSCRIPTCOMPONENTTYPE') }}
),

-- Speakers
speakers as (
    select
        transcriptpersonid,
        transcriptpersonname,
        speakertypeid,
        companyname as speaker_company
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQTRANSCRIPTPERSON') }}
),

transformed as (
    select
        -- Primary Keys (unified RAG schema)
        md5(concat_ws('|',
            cast(s.event_id as varchar),
            cast(s.transcript_component_id as varchar)
        )) as unique_id,
        cast(s.event_id as varchar) as parent_source_id,
        try_cast(c.cik as integer) as cik,

        -- Context
        'TRANSCRIPT' as source_type,
        case
            when regexp_substr(s.event_headline, '(Q[1-4]|H[1-2]|FY)\\s*(\\d{4})', 1, 1, 'e', 1) is not null
                 and regexp_substr(s.event_headline, '(Q[1-4]|H[1-2]|FY)\\s*(\\d{4})', 1, 1, 'e', 2) is not null
            then regexp_substr(s.event_headline, '(Q[1-4]|H[1-2]|FY)\\s*(\\d{4})', 1, 1, 'e', 2)
                 || '-' || regexp_substr(s.event_headline, '(Q[1-4]|H[1-2]|FY)\\s*(\\d{4})', 1, 1, 'e', 1)
            else null
        end as fiscal_period,
        date(coalesce(s.event_date_utc, s.announced_date_utc)) as event_date,

        -- Attribution (unified columns)
        case sp.speakertypeid
            when 1 then 'OPERATOR'
            when 2 then 'EXECUTIVE'
            when 3 then 'ANALYST'
            else 'OTHER'
        end as attribution_role,
        sp.transcriptpersonname as attribution_name,
        case ctype.transcriptcomponenttypename
            when 'Presentation Section' then 'PRESENTATION_SECTION'
            when 'Presenter Speech' then 'PRESENTATION'
            when 'Presentation Operator Message' then 'PRESENTATION'
            when 'Question And Answer Section' then 'QA_SECTION'
            when 'Question' then 'QA_SESSION'
            when 'Answer' then 'QA_SESSION'
            when 'Question and Answer Operator Message' then 'QA_SESSION'
            else 'OTHER'
        end as context_tag,

        -- The Content
        s.component_text as text_chunk,
        null::varchar as summary_blob,  -- To be populated by downstream LLM processing
        s.component_order as chunk_sequence,

        -- Vectors (placeholder)
        null::array as embedding_vector,  -- To be populated by embedding model

        -- Additional metadata (provider-specific, kept for debugging)
        s.company_id as spglobal_company_id,
        s.transcript_id,
        s.transcript_component_id,
        s.event_headline,
        sp.speakertypeid as speaker_type_id,
        sp.speaker_company,
        ctype.transcriptcomponenttypename as component_type_name,
        ct.transcriptcollectiontypename as transcript_version,
        s.audio_length_sec,

        -- Metadata
        'spglobal_capiq' as source_system,
        current_timestamp() as ingested_at,
        current_timestamp() as updated_at

    from source_data s

    -- Join reference tables
    left join companies c on s.company_id = c.companyid
    left join collection_types ct on s.transcript_collection_type_id = ct.transcriptcollectiontypeid
    left join component_types ctype on s.component_type_id = ctype.transcriptcomponenttypeid
    left join speakers sp on s.speaker_id = sp.transcriptpersonid

    where c.cik is not null  -- Only companies with CIK (SEC filers)
      and s.component_text is not null
      and trim(s.component_text) != ''  -- Skip empty text
)

select * from transformed

{% if is_incremental() %}
where unique_id not in (
    select unique_id from {{ this }}
)
{% endif %}
