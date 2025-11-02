{{ config(snowflake_warehouse=var('snowflake_warehouse', default='EULER'), materialized="incremental", unique_key=["transaction_hash", "event_index"]) }}

{{ euler_ProxyCreated("linea", "0x84711986Fd3BF0bFe4a8e6d7f4E22E67f7f27F04") }}