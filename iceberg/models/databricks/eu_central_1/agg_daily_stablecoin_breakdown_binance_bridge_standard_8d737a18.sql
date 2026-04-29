{{
    config(
        materialized='incremental_unity_catalog_delete_insert',
        alias='agg_daily_stablecoin_breakdown_binance_bridge_standard_8d737a18',
        database="ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1",
        schema="tether",
        snowflake_warehouse='ICEBERG_SHARING',
        incremental_key="DATE",
        partition_by="DATE",
    )
}}

{% set backfill_date = var('backfill_date', none) %}

select * from {{ source('prod', 'agg_daily_stablecoin_breakdown_binance_bridge_standard_8d737a18') }}
where 1=1
{% if is_incremental_unity_catalog() %}
    and date >= (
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
