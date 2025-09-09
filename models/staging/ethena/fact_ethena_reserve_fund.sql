{{
    config(
        materialized='table',
        snowflake_warehouse='ETHENA'
    )
}}

{{forward_filled_address_balances('ethereum', 'ethena', 'pool')}}