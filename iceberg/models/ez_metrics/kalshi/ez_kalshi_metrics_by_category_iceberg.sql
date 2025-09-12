{{
  config(
    materialized="table",
    table_format="iceberg",
    database="ARTEMIS_ICEBERG",
    schema="KALSHI",
    external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
    alias="EZ_METRICS_BY_CATEGORY",
    post_hook = "{{ merge_tags_dict({
      'duckdb': 'true',
      'order_by': 'date, category'
    }) }}"
  )
}}

select
  * exclude(date),
  date::timestamp_ntz(6) as date
from kalshi.prod_core.ez_metrics_by_category