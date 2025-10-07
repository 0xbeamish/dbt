{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="BRIDGE_MD",
    )
}}

{{ get_superchain_l1_native_bridges('0xeb9bf100225c214Efc3E7C651ebbaDcF85177607', 'soneium') }}
