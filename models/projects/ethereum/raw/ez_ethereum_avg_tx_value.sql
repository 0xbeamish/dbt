{{ 
    config(
        materialized='incremental',
        unique_key=['date'],
        snowflake_warehouse="ethereum",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        incremental_strategy="merge"
    ) 
}}

{{ get_avg_tx_value('ethereum') }}