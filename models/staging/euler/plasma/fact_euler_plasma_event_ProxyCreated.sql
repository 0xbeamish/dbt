{{ config(snowflake_warehouse=var('snowflake_warehouse', default='EULER'), materialized="incremental", unique_key=["transaction_hash", "event_index"]) }}

{{ euler_ProxyCreated("plasma", "0x42388213c6f56d7e1477632b58ae6bba9adeeea3") }}