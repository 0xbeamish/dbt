{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="MORPHO",
        unique_key=["transaction_hash","event_index"],
    )
}}

{{morpho_event_WithdrawCollateral('polygon', '0x1bF0c2541F820E775182832f06c0B7Fc27A25f67', 'morpho')}}