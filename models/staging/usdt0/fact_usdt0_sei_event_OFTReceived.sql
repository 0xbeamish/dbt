{{config(materialized="incremental", snowflake_warehouse='USDT0', unique_key=["transaction_hash", "event_index"])}}
{{OFTRecieved('sei', '0x56fe74a2e3b484b921c447357203431a3485cc60', '0x9151434b16b9763660705744891fa906f660ecc5','tether', 6)}}
