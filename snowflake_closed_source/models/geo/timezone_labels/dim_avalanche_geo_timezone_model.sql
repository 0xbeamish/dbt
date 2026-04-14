{{ config(materialized="table", snowflake_warehouse="TIMEZONE") }}

{{ timezone_buckets("avalanche") }}
