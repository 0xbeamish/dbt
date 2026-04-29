{{
  config(
    materialized="table",
    table_format="iceberg",
    database="ARTEMIS_ICEBERG",
    schema="PARADEX",
    external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
    alias="EZ_METRICS_BY_PRODUCT",
    post_hook = "{{ merge_tags_dict({
      'duckdb': 'true',
      'order_by': 'date, product'
    }) }}",
    snowflake_warehouse='ICEBERG_SHARING'
  )
}}

select
  * exclude(date),
  date::timestamp_ntz(6) as date
from results.ez_metrics_by_dimension.ez_paradex_metrics_by_product