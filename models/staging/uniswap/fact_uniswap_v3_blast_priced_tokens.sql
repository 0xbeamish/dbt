{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
    
        enabled=false,)
}}

{{fact_dex_priced_tokens('uniswap', 'v3', 'blast')}}
