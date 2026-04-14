{{ config(
    materialized='incremental',
    unique_key='unique_id',
    tags = ["sui", "bitcoin-data"]
) }}

{% set max_epoch = get_max_timestamp(this, 'epoch') %}

SELECT DISTINCT
    JSON_EXTRACT_SCALAR(event_json, '$.blob_id') AS blob_id,
    DATE(TIMESTAMP_MILLIS(timestamp_ms)) AS deleted_date,
    epoch,
    JSON_EXTRACT_SCALAR(event_json, '$.blob_id') || "-" || CAST(timestamp_ms AS STRING) AS unique_id
FROM {{ source("SUI_BIGQUERY", "EVENT") }}
WHERE event_type = '0xfdc88f7d7cf30afab2f82e8380d11ee8f70efb90e863d1de8616fae1bb09ea77::events::BlobDeleted'
    {% if is_incremental() %}
        AND epoch > {{ max_epoch }}
    {% endif %}