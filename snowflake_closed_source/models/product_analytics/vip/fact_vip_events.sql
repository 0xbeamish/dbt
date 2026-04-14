{{ config(
    materialized='table',
    tags=['product_analytics'],
    cluster_by=['event_date'],
    snowflake_warehouse='PRODUCT_ANALYTICS',
    database='PRODUCT_ANALYTICS',
    schema='CORE'
) }}


SELECT
    event_date,
    CASE 
        WHEN LOWER(email) ILIKE '%@consensys.net' THEN 'Consensys'
        WHEN LOWER(email) ILIKE '%@grayscale.com' THEN 'Grayscale'
        WHEN LOWER(email) ILIKE '%@vaneck.com' THEN 'VanEck'
        WHEN LOWER(email) ILIKE '%@panteracapital.com' THEN 'Pantera Capital'
        WHEN LOWER(email) ILIKE '%@franklintempleton.com' THEN 'Franklin Templeton'
        WHEN LOWER(email) ILIKE '%@ribbitcap.com' THEN 'Ribbit Capital'
        WHEN LOWER(email) ILIKE '%@spglobal.com' THEN 'S&P Global'
        ELSE NULL
    END AS company,
    email,
    event_source,
    event_type,
    symbol,
    metric,
    url_path,
    total_events,
    event_records
FROM {{ ref('ez_product_events') }}
WHERE 
    -- Only include VIP users (users with identified companies)
    (LOWER(email) ILIKE '%@consensys.net'
     OR LOWER(email) ILIKE '%@grayscale.com'
     OR LOWER(email) ILIKE '%@vaneck.com'
     OR LOWER(email) ILIKE '%@panteracapital.com'
     OR LOWER(email) ILIKE '%@franklintempleton.com'
     OR LOWER(email) ILIKE '%@ribbitcap.com'
     OR LOWER(email) ILIKE '%@spglobal.com')
ORDER BY 
    event_date DESC,
    company,
    email,
    event_source,
    total_events DESC
