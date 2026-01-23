{{
    config(
        materialized='incremental',
        snowflake_warehouse=var('snowflake_warehouse', default='BANANAGUN'),
        unique_key='contract_address'
    ,
        enabled=false,)
}}

{{ get_bananagun_contracts('blast') }}