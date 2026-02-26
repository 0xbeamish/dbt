{{
    config(
        materialized="view",
        database="GOLD",
        schema="EQUITIES",
        snowflake_warehouse="EQUITIES_S",
        tags=["nextgen_equities", "ai_agent_enabled"]
    )
}}

/*
    GOLD layer: Investment Memo Sections

    View over DLT_LANDING.RAW_MEMO_SECTIONS.CORE_MEMO_SECTIONS that cleans up content:
    1. Unwraps JSON-wrapped content ({"text": "..."}) → plain text
    2. Converts escaped newlines (\\n) → actual newlines
    3. Strips surrounding double-quotes from content

    data-svc writes to DLT_LANDING, reads from this GOLD view.
    Using a VIEW (not table) so reads immediately reflect writes.
*/

select
    _DLT_ID as ID,
    CIK,
    TICKER,
    COMPANY_NAME,
    SECTION,
    INSTRUCTIONS,
    HEADER,
    LABEL,

    -- Clean up content: unwrap JSON, fix escaped newlines, strip quotes
    TRIM(
        REPLACE(
            COALESCE(
                TRY_PARSE_JSON(CONTENT):text::VARCHAR,
                CONTENT
            ),
            '\\n',
            '\n'
        ),
        '"'
    ) as CONTENT,

    SOURCES,
    PROMPT_TYPE,
    CREATED_AT

from {{ source('DLT_MEMO_SECTIONS', 'CORE_MEMO_SECTIONS') }}
