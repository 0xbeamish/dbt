{{
    config(
        materialized='incremental_unity_catalog_delete_insert',
        alias='minipay_registered_addresses',
        database="ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1",
        schema="tether",
        snowflake_warehouse='ICEBERG_SHARING',
        incremental_key="FIRST_TX",
        partition_by="FIRST_TX",
    )
}}

{% set backfill_date = var('backfill_date', none) %}

select * from {{ source('prod', 'minipay_registered_addresses') }}
where 1=1
{% if is_incremental_unity_catalog() %}
    and first_tx >= (
        {% if backfill_date %}
            '{{ backfill_date }}'::date
        {% else %}
            case
                when dayofweek(sysdate()) = 0
                then dateadd('day', -14, sysdate())
                else dateadd('day', -3, sysdate())
            end
        {% endif %}
    )
{% endif %}
