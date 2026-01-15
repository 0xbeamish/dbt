{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="LISTA",
        unique_key=["transaction_hash","event_index"],
    )
}}

{{morpho_event_WithdrawCollateral('bsc', '0x8F73b65B4caAf64FBA2aF91cC5D4a2A1318E5D8C', 'lista')}}