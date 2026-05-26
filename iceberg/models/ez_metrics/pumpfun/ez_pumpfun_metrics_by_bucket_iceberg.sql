{{
  config(
    materialized="table",
    table_format="iceberg",
    database="ARTEMIS_ICEBERG",
    schema="PUMPFUN",
    external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
    alias="EZ_METRICS_BY_BUCKET",
    post_hook = "{{ merge_tags_dict({
      'duckdb': 'true',
      'order_by': 'bucket'
    }) }}",
    snowflake_warehouse='ICEBERG_SHARING'
  )
}}

select
  * 
from RESULTS.EZ_METRICS_BY_DIMENSION.ez_pumpfun_metrics_by_bucket