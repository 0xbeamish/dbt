{{
    config(
        materialized='incremental',
        snowflake_warehouse=var('snowflake_warehouse', default='BANANAGUN'),
        unique_key=['transaction_hash','index']
    ,
        enabled=false,)
}}

{{ get_bananagun_fees('blast') }}
