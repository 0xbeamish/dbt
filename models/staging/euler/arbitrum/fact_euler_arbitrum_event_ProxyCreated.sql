{{ config(snowflake_warehouse=var('snowflake_warehouse', default='EULER'), materialized="incremental", unique_key=["transaction_hash", "event_index"]) }}

{{ euler_ProxyCreated("arbitrum", "0x78Df1CF5bf06a7f27f2ACc580B934238C1b80D50") }}