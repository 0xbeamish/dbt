{{config(materialized="incremental", unique_key="address", snowflake_warehouse='RIPPLE') }}

{{ distinct_eoa_addresses("ripple") }}