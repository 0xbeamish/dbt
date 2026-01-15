{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="MORPHO",
        unique_key=["transaction_hash","event_index"],
    )
}}

{{morpho_event_WithdrawCollateral('katana', '0xD50F2DffFd62f94Ee4AEd9ca05C61d0753268aBc', 'morpho')}}