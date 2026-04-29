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
from pumpfun.prod_core.ez_metrics_by_bucket