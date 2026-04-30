{{ 
    config(
        partition_by='date', 
        materialized='incremental',
        snowflake_warehouse='COMMON'
) }}

select *
from {{ source('BASE_FLIPSIDE', 'ez_token_transfers') }}