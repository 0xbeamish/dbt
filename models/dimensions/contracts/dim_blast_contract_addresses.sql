{{ 
    config(
        materialized="incremental",
        unique_key="contract_address",
        snowflake_warehouse="BLAST"
    ,
        enabled=false,)
}}

{{distinct_contract_addresses("blast")}}
