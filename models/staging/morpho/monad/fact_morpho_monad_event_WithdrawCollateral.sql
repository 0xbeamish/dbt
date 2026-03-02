{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="MORPHO",
        unique_key=["transaction_hash","event_index"],
    )
}}

{{morpho_event_WithdrawCollateral('monad', '0xD5D960E8C380B724a48AC59E2DfF1b2CB4a1eAee', 'morpho')}}
