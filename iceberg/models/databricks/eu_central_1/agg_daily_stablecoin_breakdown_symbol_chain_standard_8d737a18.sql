{{
    config(
        materialized='incremental_unity_catalog_delete_insert',
        alias='agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18',
        database="ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1",
        schema="tether",
        snowflake_warehouse='ICEBERG_SHARING',
        incremental_key="DATE_DAY",
        partition_by="DATE_DAY",
    )
}}

{% set backfill_date = var('backfill_date', none) %}

select * from {{ source('prod', 'agg_daily_stablecoin_breakdown_symbol_chain_standard_8d737a18') }}
where 1=1
{% if is_incremental_unity_catalog() %}
    and date_day >= (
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
