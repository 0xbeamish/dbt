{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="MORPHO",
        unique_key=["transaction_hash","event_index"],
    )
}}

{{morpho_event_WithdrawCollateral('plasma', '0x2fF74A46536f5c67ef5A42FD5B4e2Ed8A2cee249', 'morpho')}}