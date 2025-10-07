{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="BRIDGE_MD",
    )
}}

{{ get_superchain_l1_native_bridges('0x470458C91978D2d929704489Ad730DC3E3001113', 'worldchain') }}
