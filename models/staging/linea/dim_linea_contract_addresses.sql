{{ 
    config(
        materialized="incremental",
        unique_key="contract_address",
        snowflake_warehouse="LINEA"
    )
}}

{{distinct_contract_addresses("linea")}}