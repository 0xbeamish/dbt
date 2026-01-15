{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="MORPHO",
        unique_key=["transaction_hash","event_index"],
    )
}}

{{morpho_event_AccrueInterest('ethereum', '0xbbbbbbbbbb9cc5e90e3b3af64bdaf62c37eeffcb', 'morpho')}}

