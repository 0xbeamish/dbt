{{config(materialized="incremental", snowflake_warehouse="CELO", unique_key=["transaction_hash", "transfer_index"])}}

with celo_transfers as (
    {{ standard_8d737a18_transfers('celo') }}
)

select * from celo_transfers
