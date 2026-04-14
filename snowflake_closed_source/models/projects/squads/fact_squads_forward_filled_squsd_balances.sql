{{config(
    materialized="table",
    snowflake_warehouse="BALANCES_XL"
)}}

{{
    token_balance_forward_filled(
        'solana'
        , '8D9XrAWLNHYY3skSrpgkcwrr3zTp7Jr5pkiQyjfsiv7t'
        , 'SQUSD'
    )
}}