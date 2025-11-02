{{ config(snowflake_warehouse=var('snowflake_warehouse', default='EULER'), materialized="incremental", unique_key=["transaction_hash", "event_index"]) }}

{{ euler_VaultStatus("unichain", "0xbAd8b5BDFB2bcbcd78Cc9f1573D3Aad6E865e752") }}