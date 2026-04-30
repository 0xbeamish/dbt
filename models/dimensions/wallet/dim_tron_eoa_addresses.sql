{{config(materialized="incremental", unique_key="address", snowflake_warehouse='TRON') }}

{{ distinct_eoa_addresses("tron") }}