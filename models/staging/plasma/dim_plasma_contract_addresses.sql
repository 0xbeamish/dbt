{{
    config(
        materialized='incremental',
        unique_key='contract_address',
        snowflake_warehouse="PLASMA"
    )
}}
{{distinct_contract_addresses("plasma")}}