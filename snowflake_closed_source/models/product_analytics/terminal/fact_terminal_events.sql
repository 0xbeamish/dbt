{{ config(
    materialized='incremental',
    unique_key='event_row_id',
    incremental_strategy='merge',
    cluster_by=['event_date'],
    tags=['product_analytics'],
    snowflake_warehouse='PRODUCT_ANALYTICS',
    database='PRODUCT_ANALYTICS',
    schema='CORE'
) }}

WITH persons AS (
    SELECT
        "distinct_id",
        ("properties"::VARIANT):email::STRING AS resolved_email
    FROM {{ source('posthog', 'artemis_frontend_persons') }}
),

base AS (
    SELECT
        e."timestamp" AS event_ts,
        DATE_TRUNC('day', e."timestamp")::DATE AS event_date,
        DATE_TRUNC('week', e."timestamp")::DATE AS week_start,

        e."distinct_id" AS distinct_id,
        (e."properties"::VARIANT):"$session_id"::STRING AS session_id,
        (e."properties"::VARIANT):"$host"::STRING AS host,
        e."event" = '$pageview' AS is_pageview,
        e."event" ILIKE '$autocapture%' AS is_autocapture,
        e."event" AS event_type,
        (e."properties"::VARIANT):"$geoip_country_name"::STRING AS geo_country,
        (e."properties"::VARIANT):"$device_type"::STRING AS device_type,
        (e."properties"::VARIANT):"$session_entry_referring_domain"::STRING AS referring_domain,
        (e."properties"::VARIANT):"$current_url"::STRING AS full_url,

        CASE
            WHEN COALESCE(
                NULLIF(SPLIT_PART(SPLIT_PART((e."properties"::VARIANT):"$current_url"::STRING, '?', 1), '/', 4), ''),
                'home'
            ) = 'home'
            THEN '/home'
            WHEN SPLIT_PART(SPLIT_PART((e."properties"::VARIANT):"$current_url"::STRING, '?', 1), '/', 4) IN ('asset', 'assets', 'project', 'projects')
            THEN '/assets'
            ELSE '/' || SPLIT_PART(SPLIT_PART((e."properties"::VARIANT):"$current_url"::STRING, '?', 1), '/', 4)
        END AS url_path

    FROM {{ source('posthog', 'artemis_frontend_events') }} e
    WHERE (e."event" IN ('$pageview') OR e."event" ILIKE '$autocapture%')
        AND (
            (e."properties"::VARIANT):"$current_url"::STRING ILIKE 'https://app.artemisanalytics.com/%'
            OR (e."properties"::VARIANT):"$current_url"::STRING ILIKE 'https://app.artemis.xyz/%'
        )
        {% if is_incremental() %}
        AND e."timestamp" >= (
            SELECT COALESCE(MAX(event_ts), '1970-01-01'::TIMESTAMP_NTZ)
            FROM {{ this }}
        )
        {% endif %}
),

joined AS (
    SELECT
        b.*,
        p.resolved_email AS email,
        MD5(
            TO_VARCHAR(b.event_ts) || ':' ||
            COALESCE(b.distinct_id, '') || ':' ||
            COALESCE(b.event_type, '') || ':' ||
            COALESCE(b.full_url, '')
        ) AS event_row_id
    FROM base b
    LEFT JOIN persons p ON b.distinct_id = p."distinct_id"
    WHERE (
        p.resolved_email IS NULL OR (
            LOWER(p.resolved_email) NOT LIKE '%@artemisanalytics.xyz' AND
            LOWER(p.resolved_email) NOT LIKE '%@artemis.xyz' AND
            LOWER(p.resolved_email) NOT LIKE '%@artemisanalytics.com'
        )
    )
      AND (b.host IS NULL OR NOT REGEXP_LIKE(b.host, '^(localhost|127\\.0\\.0\\.1)(:|$)', 'i'))
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY b.event_ts, b.distinct_id, b.event_type, b.full_url 
        ORDER BY b.event_ts
    ) = 1
)

SELECT *
FROM joined