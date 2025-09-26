{{config(materialized="table",snowflake_warehouse="MYX")}}


{{forward_filled_address_balances('bsc', 'myx', 'pool')}}