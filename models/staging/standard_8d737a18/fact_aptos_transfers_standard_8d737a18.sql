{{config(materialized="incremental", snowflake_warehouse="APTOS_LG", unique_key=["transaction_hash", "transfer_index"])}}

with aptos_transfers as (
    {{ standard_8d737a18_transfers('aptos') }}
)

select * from aptos_transfers

