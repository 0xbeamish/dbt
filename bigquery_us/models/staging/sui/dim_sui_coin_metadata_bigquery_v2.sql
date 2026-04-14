{{ config(materialized="incremental", unique_key="address", tags=["sui", "bitcoin-data"]) }}

-- Get the max epoch from the current table (for incremental logic)
{% set max_epoch = get_max_timestamp(this, 'epoch') %}

SELECT
  CAST(JSON_EXTRACT_SCALAR(object_json, '$.decimals') AS INT64) AS decimals,
  REGEXP_EXTRACT(struct_tag, r'<([^:>]+)::') AS address_short,
  REGEXP_EXTRACT(struct_tag, r'CoinMetadata<([^>]+)>') AS address, 
  REGEXP_EXTRACT(struct_tag, r'<.*::([^:>]+)>') AS symbol,
  epoch
FROM {{ source("SUI_BIGQUERY", "OBJECT") }}
WHERE 1=1
  AND type_ LIKE '%Metadata%'
  AND object_status = 'Created'
  AND JSON_EXTRACT_SCALAR(object_json, '$.decimals') IS NOT NULL

  {% if is_incremental() %}
    AND epoch > {{ max_epoch }}
  {% endif %}
