{{config(
    materialized="table",
    snowflake_warehouse="BALANCES_XL"
)}}

{{
    token_balance_forward_filled(
        'solana'
        , 'DZDmictk59W6FywCTSWM1hYubawbaMJnCch74oiQYrJQ'
        , 'Kamino'
    )
}}