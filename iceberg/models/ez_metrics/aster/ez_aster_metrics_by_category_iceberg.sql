{{
  config(
    materialized="table",
    table_format="iceberg",
    database="ARTEMIS_ICEBERG",
    schema="ASTER",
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
  * EXCLUDE(DATE),
    DATE::TIMESTAMP_NTZ(6) AS DATE
from results.ez_metrics_by_dimension.ez_aster_metrics_by_category
