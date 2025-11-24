{{
    config(
        materialized='incremental',
        unique_key='contract_address',
        snowflake_warehouse="MONAD"
    )
}}
{{distinct_contract_addresses("monad")}}