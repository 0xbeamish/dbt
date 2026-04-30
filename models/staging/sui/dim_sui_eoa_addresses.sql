{{config(materialized="table", snowflake_warehouse='SUI') }}

{{ distinct_eoa_addresses("sui") }}