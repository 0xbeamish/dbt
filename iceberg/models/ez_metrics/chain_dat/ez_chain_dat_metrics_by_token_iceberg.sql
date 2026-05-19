{{
  config(
    materialized="table",
    table_format="iceberg",
    database="ARTEMIS_ICEBERG",
    schema="CHAIN_DAT",
    external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
    alias="EZ_METRICS_BY_TOKEN",
    post_hook = "{{ merge_tags_dict({
      'duckdb': 'true',
      'order_by': 'date, token'
    }) }}",
    snowflake_warehouse='ICEBERG_SHARING'
  )
}}

select
  * exclude(date),
  date::timestamp_ntz(6) as date
from RESULTS.EZ_METRICS_BY_DIMENSION.EZ_CHAIN_DAT_METRICS_BY_TOKEN