{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="HYPERLEND"
    )
}}

{{ aave_liquidation_revenue("hyperevm", "hyperlend", "0x00A89d7a5A02160f20150EbEA7a2b5E4879A1A8b", version="v3") }}