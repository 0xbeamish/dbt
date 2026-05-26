{{
  config(
    materialized="table",
    table_format="iceberg",
    database="ARTEMIS_ICEBERG",
    schema="ETHEREUM",
    external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
    alias="EZ_METRICS_BY_ETF",
    post_hook = "{{ merge_tags_dict({
      'duckdb': 'true',
      'order_by': 'date, etf'
    }) }}",
    snowflake_warehouse='ICEBERG_SHARING'
  )
}}

select
  * exclude(date),
  date::timestamp_ntz(6) as date
from RESULTS.EZ_METRICS_BY_DIMENSION.ez_ethereum_metrics_by_etf
