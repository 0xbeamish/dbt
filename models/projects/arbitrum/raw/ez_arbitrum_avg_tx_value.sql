{{ 
    config(
        materialized='incremental',
        unique_key=['date'],
        snowflake_warehouse="arbitrum",
        database="arbitrum",
        schema="raw",
        incremental_strategy="merge"
    ) 
}}

{{ get_avg_tx_value('arbitrum') }}