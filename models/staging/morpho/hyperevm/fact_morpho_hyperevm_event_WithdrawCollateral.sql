{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="MORPHO",
        unique_key=["transaction_hash","event_index"],
    )
}}

{{morpho_event_WithdrawCollateral('hyperevm', '0x68e37dE8d93d3496ae143F2E900490f6280C57cD', 'morpho')}}
