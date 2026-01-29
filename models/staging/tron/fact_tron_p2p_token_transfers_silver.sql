{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "from_address", "to_address", "token_address", "amount"],
    )
}}

{{ p2p_token_transfers("tron") }}