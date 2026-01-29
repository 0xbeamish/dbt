{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "from_address", "to_address", "amount"],
    )
}}

{{ p2p_native_transfers("tron") }}