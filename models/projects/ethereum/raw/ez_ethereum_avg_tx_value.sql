{{ 
    config(
        meta={"share_view_name": "ez_ethereum_avg_tx_value"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized='incremental',
        unique_key=['date'],
        snowflake_warehouse="ethereum",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        incremental_strategy="merge"
    ) 
}}

{{ get_avg_tx_value('ethereum') }}