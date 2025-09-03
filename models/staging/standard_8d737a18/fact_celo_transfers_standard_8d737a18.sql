{{config(materialized="incremental", snowflake_warehouse="CELO", unique_key=["transaction_hash", "transfer_index", "trace_index"])}}

{{ standard_8d737a18_transfers('celo') }}