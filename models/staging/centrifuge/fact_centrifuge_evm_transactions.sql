{{
    config(
        materialized="table",
        snowflake_warehouse="CENTRIFUGE",
        tags=["deprecated"],
        group="deprecated",
    )
}}

{{ parse_parity_evm_transaction_parquets('centrifuge', 'centrifuge') }}
