{{ config(enabled=false, materialized="incremental", unique_key="pool_address", tags=["sui", "bitcoin-data"]) }}

{% set max_epoch = get_max_timestamp(this, 'epoch') %}

SELECT
    e.epoch,
    CAST(JSON_EXTRACT_SCALAR(e.event_json, '$.pool_id') AS STRING) AS pool_address,
    '0x' || CAST(JSON_EXTRACT_SCALAR(e.event_json, '$.type_x.name') AS STRING) AS token_address_a,
    '0x' || CAST(JSON_EXTRACT_SCALAR(e.event_json, '$.type_y.name') AS STRING) AS token_address_b
FROM {{ source("SUI_BIGQUERY", "EVENT") }} e
WHERE e.event_type = '0x70285592c97965e811e0c6f98dccc3a9c2b4ad854b3594faab9597ada267b860::create_pool::PoolCreatedEvent'
    {% if is_incremental() %}
    AND e.epoch > {{ max_epoch }}
    {% endif %}

