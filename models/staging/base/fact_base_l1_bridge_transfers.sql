{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index", "event_name"],
        snowflake_warehouse="BRIDGE_MD",
    )
}}

with 
l1standardbridge as (
    {{ get_superchain_l1_native_bridges('0x3154Cf16ccdb4C6d922629664174b904d80F2C35', 'base') }}
)
, portalbridge as (
    {{ get_superchain_l1_portal_bridges('base') }}
)

select * from l1standardbridge
union all
select * from portalbridge
