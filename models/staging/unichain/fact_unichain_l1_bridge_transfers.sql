{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="BRIDGE_MD",
    )
}}

{{ get_superchain_l1_native_bridges('0x81014F44b0a345033bB2b3B21C7a1A308B35fEeA', 'unichain') }}
