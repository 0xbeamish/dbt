{{
  config(
    materialized="table",
    table_format="iceberg",
    database="ARTEMIS_ICEBERG",
    schema="EDGEX",
    external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
    alias="EZ_METRICS_BY_TOKEN_TYPE",
    post_hook = "{{ merge_tags_dict({
      'duckdb': 'true',
      'order_by': 'date, token_type'
    }) }}",
    snowflake_warehouse='ICEBERG_SHARING'
  )
}}

select
  * exclude(date),
  date::timestamp_ntz(6) as date
from RESULTS.EZ_METRICS_BY_DIMENSION.ez_edgex_metrics_by_token_type

