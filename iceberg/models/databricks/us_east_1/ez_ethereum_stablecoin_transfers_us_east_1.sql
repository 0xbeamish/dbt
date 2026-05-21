{{
    config(
        materialized='incremental_unity_catalog_delete_insert',
        alias='ez_ethereum_stablecoin_transfers',
        database="ARTEMIS_ICEBERG_UNITY_CATALOG_US_EAST_1",
        schema="prod",
        snowflake_warehouse='ICEBERG_SHARING',
        incremental_key='DATE',
        partition_by="date",
    )
}}

{% set backfill_date = var('backfill_date', none) %}

select * from RESULTS.EZ_METRICS_RAW.ez_ethereum_stablecoin_transfers
where 1=1
{% if is_incremental_unity_catalog() %}
    and "DATE" >= (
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
