{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="INK",
    )
}}

{{ get_superchain_l1_native_bridges('0x88FF1e5b602916615391F55854588EFcBB7663f0', 'ink') }}
