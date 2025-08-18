{{config(materialized="incremental", snowflake_warehouse="APTOS_LG", unique_key=["transaction_hash", "transfer_index"])}}

{{ standard_8d737a18_transfers('aptos') }}

