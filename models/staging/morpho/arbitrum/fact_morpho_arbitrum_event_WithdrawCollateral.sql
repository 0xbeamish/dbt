{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="MORPHO",
        unique_key=["transaction_hash","event_index"],
    )
}}

{{morpho_event_WithdrawCollateral('arbitrum', '0x6c247b1F6182318877311737BaC0844bAa518F5e', 'morpho')}}