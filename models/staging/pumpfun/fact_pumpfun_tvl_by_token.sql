{{
    config( 
        materialized="incremental",
        snowflake_warehouse="PUMPFUN",
        unique_key='unique_id'
    )
}}

{{
    forward_filled_address_balances(
        'solana'
        , 'pumpfun'
        , 'amm_pool'
    )
}}