{{ 
    config(
        materialized='incremental',
        unique_key=['date'],
        snowflake_warehouse="ethereum",
        database="ethereum",
        schema="raw",
        incremental_strategy="merge"
    ) 
}}

{{ get_avg_tx_value('ethereum') }}