{{config(materialized="incremental", snowflake_warehouse='USDT0', unique_key=["transaction_hash", "event_index"])}}
{{OFTRecieved('plasma', '0x02ca37966753bDdDf11216B73B16C1dE756A7CF9', '0xB8CE59FC3717ada4C02eaDF9682A9e934F625ebb', 'tether', 6)}}

