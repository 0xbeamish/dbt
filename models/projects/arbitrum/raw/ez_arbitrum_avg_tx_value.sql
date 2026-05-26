{{ 
    config(
        meta={"share_view_name": "ez_arbitrum_avg_tx_value"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized='incremental',
        unique_key=['date'],
        snowflake_warehouse="arbitrum",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        incremental_strategy="merge"
    ) 
}}

{{ get_avg_tx_value('arbitrum') }}