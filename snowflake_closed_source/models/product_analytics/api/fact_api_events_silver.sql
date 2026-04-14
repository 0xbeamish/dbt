{{ config(
    materialized='incremental',
    unique_key='id',
    incremental_strategy='merge',
    tags=['product_analytics'],
    snowflake_warehouse='PRODUCT_ANALYTICS',
    database='PRODUCT_ANALYTICS',
    schema='CORE'
) }}

WITH src AS (
    SELECT
        PARSE_JSON(JSON_RAW) AS log
    FROM {{ source('datadog', 'fact_datadog_archive') }}
    {% if is_incremental() %}
    -- Only process new data since last run
    WHERE TRY_TO_TIMESTAMP_NTZ(PARSE_JSON(JSON_RAW):date::STRING) >= (
        SELECT COALESCE(MAX(event_ts), '1970-01-01'::TIMESTAMP_NTZ)
        FROM {{ this }}
    )
    {% endif %}
)

SELECT
    /* top-level */
    log:_id::STRING                                  AS id,
    TRY_TO_TIMESTAMP_NTZ(log:date::STRING)           AS event_ts,
    log:service::STRING                              AS service,
    log:status::STRING                               AS status,
    log:source::STRING                               AS source,
    log:host::STRING                                 AS host,

    /* attributes (root) */
    log:attributes:duration::FLOAT                   AS req_duration_ms,
    log:attributes:env::STRING                       AS env,
    log:attributes:host::STRING                      AS dyno_host,

    /* HTTP */
    log:attributes:http:method::STRING               AS http_method,
    log:attributes:http:status_code::INT             AS http_status,
    log:attributes:http:status_category::STRING      AS http_status_cat,
    log:attributes:http:url::STRING                  AS http_url,
    log:attributes:http:url_details:path::STRING     AS url_path,
    log:attributes:http:url_details:queryString:symbols::STRING    AS q_symbols,
    TRY_TO_DATE(REPLACE(REPLACE(log:attributes:http:url_details:queryString:startDate::STRING, '%3A', ':'), '%2F', '/')) AS q_start_date,
    TRY_TO_DATE(REPLACE(REPLACE(log:attributes:http:url_details:queryString:endDate::STRING, '%3A', ':'), '%2F', '/')) AS q_end_date,
    log:attributes:http:url_details:queryString:summarize::STRING  AS q_summarize,

    /* network */
    log:attributes:network:bytes_written::NUMBER     AS bytes_written,
    log:attributes:network:client:ip::STRING         AS client_ip,
    log:attributes:network:client:geoip:country:name::STRING  AS client_country,
    log:attributes:network:client:geoip:subdivision:name::STRING AS client_region,
    log:attributes:network:client:geoip:city:name::STRING      AS client_city,

    /* load balancer */
    log:attributes:load_balancer:connect_time_unit::STRING     AS lb_unit,
    log:attributes:load_balancer:time_backend_connect::INT     AS lb_backend_connect_ms
FROM src
