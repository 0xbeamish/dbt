{{ 
    config(
        materialized='incremental',
        unique_key=['date'],
        snowflake_warehouse="base",
        database="base",
        schema="raw",
        incremental_strategy="merge"
    ) 
}}

{{ get_avg_tx_value('base') }}