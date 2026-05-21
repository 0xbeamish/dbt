{{ 
    config(
        materialized="incremental",
        unique_key="contract_address",
        snowflake_warehouse="ETHEREUM",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{distinct_contract_addresses("ethereum")}}