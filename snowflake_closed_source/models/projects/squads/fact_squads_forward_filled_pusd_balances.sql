{{config(
    materialized="table",
    snowflake_warehouse="BALANCES_XL"
)}}

{{
    token_balance_forward_filled(
        'solana'
        , 'DGuwEKWqapDjicWinSk8GaPx35pn5vvXAjXyd8rAwE4u'
        , 'PUSD'
    )
}}