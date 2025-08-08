{{ 
    config(
        materialized='incremental',
        unique_key=['date'],
        snowflake_warehouse="solana",
        database="solana",
        schema="raw",
        incremental_strategy="merge"
    ) 
}}

{{ get_avg_tx_value('solana') }}