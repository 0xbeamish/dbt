{{
    config(
        materialized='incremental',
        unique_key='contract_address',
        snowflake_warehouse="CELO_LG"
    )
}}
{{distinct_contract_addresses("celo")}}