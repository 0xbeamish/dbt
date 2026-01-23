{{
    config(
        materialized='table',
        snowflake_warehouse=var('snowflake_warehouse', default='BANANAGUN')
    ,
        enabled=false,)
}}

{{ get_bananagun_trades('blast') }}
