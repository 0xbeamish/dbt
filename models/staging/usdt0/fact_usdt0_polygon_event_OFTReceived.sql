{{config(materialized="incremental", snowflake_warehouse='USDT0', unique_key=["transaction_hash", "event_index"])}}
{{OFTRecieved('polygon', '0x6BA10300f0DC58B7a1e4c0e41f5daBb7D7829e13', '0xc2132D05D31c914a87C6611C10748AEb04B58e8F','tether', 6)}}
