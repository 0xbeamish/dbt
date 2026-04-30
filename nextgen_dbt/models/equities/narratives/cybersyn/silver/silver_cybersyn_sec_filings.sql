{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "event_date"],
        database="SILVER",
        schema="CYBERSYN",
        tags=["nextgen_equities"],
        snowflake_warehouse='EQUITIES_XS'
    )
}}

/*
    SILVER layer: Cybersyn SEC Filing Sections

    This model extracts and transforms SEC filing sections into a standardized
    schema for downstream RAG consumption.

    Transformations:
    - Extract from source with substantive content filtering
    - Map item titles to context tags (RISK_FACTORS, MDA, etc.)
    - Standardize column names for unified RAG schema
    - Filter out exhibits, signatures, and very short sections

    Source: snowflake_public_data_paid.public_data.SEC_CORPORATE_REPORT_ITEM_ATTRIBUTES
*/

with source_data as (
    select
        -- Identifiers
        cik as cik_padded,
        try_cast(ltrim(cik, '0') as integer) as cik,
        adsh as accession_number,
        company_name,

        -- Time dimensions
        filed_date,
        fiscal_period,
        round(fiscal_year)::integer as fiscal_year,

        -- Filing info
        form_type,
        item_number,
        item_title,

        -- Content
        plaintext_content,
        length(plaintext_content) as content_length

    from {{ source('CYBERSYN_SEC', 'SEC_CORPORATE_REPORT_ITEM_ATTRIBUTES') }}

    -- Filter to substantive content sections
    where item_title not in (
        'Signatures',
        'Financial Statements and Exhibits',
        'Exhibit Index'
    )
      and item_number not like 'EX-%'  -- Skip exhibits
      and plaintext_content is not null
      and length(trim(plaintext_content)) > 100  -- Skip very short sections
    {% if is_incremental() %}
      and filed_date >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

transformed as (
    select
        -- Primary Keys (unified RAG schema)
        md5(concat_ws('|',
            accession_number,
            item_number,
            '0'  -- chunk_sequence (single chunk per item for now)
        )) as unique_id,
        accession_number as parent_source_id,
        cik,

        -- Context
        'FILING' as source_type,
        case
            when fiscal_period is not null and fiscal_year is not null
            then cast(fiscal_year as varchar) || '-' || fiscal_period
            else null
        end as fiscal_period,
        filed_date as event_date,

        -- Attribution (unified columns)
        'MANAGEMENT' as attribution_role,
        item_title as attribution_name,
        case
            when item_title ilike '%Risk Factor%' then 'RISK_FACTORS'
            when item_title ilike '%Management%Discussion%' or item_number like '%Item 7%' then 'MDA'
            when item_title ilike '%Legal Proceed%' then 'LEGAL_PROCEEDINGS'
            when item_title ilike '%Control%Procedure%' then 'CONTROLS'
            when item_title ilike '%Quantitative%Qualitative%' then 'MARKET_RISK'
            when item_title ilike '%Business%' and item_number like '%Item 1%' then 'BUSINESS_DESCRIPTION'
            when item_title ilike '%Properties%' then 'PROPERTIES'
            when item_title ilike '%Results of Operations%' then 'RESULTS_OPERATIONS'
            when item_title ilike '%Financial Condition%' then 'RESULTS_OPERATIONS'
            when item_title ilike '%Other Event%' then 'OTHER_EVENTS'
            when form_type = '8-K' and item_number like '%Item 2.02%' then 'EARNINGS_RELEASE'
            else 'OTHER'
        end as context_tag,

        -- The Content
        plaintext_content as text_chunk,
        null::varchar as summary_blob,  -- To be populated by downstream LLM processing
        0 as chunk_sequence,  -- For now, single chunk per item

        -- Vectors (placeholder)
        null::array as embedding_vector,  -- To be populated by embedding model

        -- Additional metadata (provider-specific)
        form_type,
        item_number,
        item_title,
        fiscal_year,

        -- Metadata
        'cybersyn' as source_system,
        current_timestamp() as ingested_at,
        current_timestamp() as updated_at

    from source_data
    where cik is not null  -- Only valid CIKs
)

select * from transformed

{% if is_incremental() %}
where unique_id not in (
    select unique_id from {{ this }}
)
{% endif %}
