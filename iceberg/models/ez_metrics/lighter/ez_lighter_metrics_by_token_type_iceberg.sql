{{
  config(
    materialized="table",
    table_format="iceberg",
    database="ARTEMIS_ICEBERG",
    schema="LIGHTER",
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
  * EXCLUDE(DATE),
    DATE::TIMESTAMP_NTZ(6) AS DATE
from RESULTS.EZ_METRICS_BY_DIMENSION.ez_lighter_metrics_by_token_type

