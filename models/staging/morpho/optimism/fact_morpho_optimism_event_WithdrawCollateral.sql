{{
    config(
        materialized="incremental",
        snowflake_warehouse="MORPHO",
        unique_key=["transaction_hash","event_index"],
    )
}}

{{morpho_event_WithdrawCollateral('optimism', '0xce95AfbB8EA029495c66020883F87aaE8864AF92', 'morpho')}}
