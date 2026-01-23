{{
    config(
        materialized='incremental',
        snowflake_warehouse=var('snowflake_warehouse', default='BANANAGUN'),
        unique_key='trade_date'
    ,
        enabled=false,)
}}

{{ get_bananagun_metrics('blast') }}
