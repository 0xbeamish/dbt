{{
  config(
    materialized="table",
    table_format="iceberg",
    database="ARTEMIS_ICEBERG",
    schema="METEORA",
    external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
    alias="EZ_METRICS_BY_CATEGORY",
    post_hook = "{{ merge_tags_dict({
      'duckdb': 'true',
      'order_by': 'date, category'
    }) }}",
    snowflake_warehouse='ICEBERG_SHARING'
  )
}}

select
  * exclude(date),
  date::timestamp_ntz(6) as date
FROM RESULTS.EZ_METRICS_BY_DIMENSION.EZ_METEORA_METRICS_BY_CATEGORY
