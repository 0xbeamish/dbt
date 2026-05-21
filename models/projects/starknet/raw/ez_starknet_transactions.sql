-- depends_on: {{ ref('fact_starknet_transactions') }}
{{
    config(
        materialized="incremental",
        unique_key="tx_hash",
        snowflake_warehouse="STARKNET_SM",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ create_ez_transactions("starknet") }}
