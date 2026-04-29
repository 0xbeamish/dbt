{{
    config(
        materialized='incremental_unity_catalog_delete_insert',
        alias='dim_all_addresses_labeled_gold',
        database="ARTEMIS_ICEBERG_UNITY_CATALOG_EU_WEST_1",
        schema="prod",
        snowflake_warehouse='ICEBERG_SHARING',
        incremental_key='LAST_UPDATED',
        partition_by="chain",
    )
}}

{% set backfill_date = var('backfill_date', none) %}

select
    * exclude (last_updated),
    last_updated::timestamp_ntz(6) as last_updated
from {{ source('prod', 'dim_all_addresses_labeled_gold') }}
where 1=1
{% if is_incremental_unity_catalog() %}
    and "LAST_UPDATED" >= (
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