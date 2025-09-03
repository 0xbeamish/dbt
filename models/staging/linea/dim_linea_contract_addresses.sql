{{ 
    config(
        materialized="incremental",
        unique_key="contract_address",
        snowflake_warehouse="ANALYTICS_XL"
    )
}}

{{distinct_contract_addresses("linea")}}