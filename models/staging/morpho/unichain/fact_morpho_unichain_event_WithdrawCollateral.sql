{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="MORPHO",
        unique_key=["transaction_hash","event_index"],
    )
}}

{{morpho_event_WithdrawCollateral('unichain', '0x8f5ae9cddb9f68de460c77730b018ae7e04a140a', 'morpho')}}