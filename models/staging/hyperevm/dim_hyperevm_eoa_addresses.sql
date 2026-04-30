{{config(materialized="table", snowflake_warehouse='HYPEREVM') }}

{{ distinct_eoa_addresses("hyperevm") }}