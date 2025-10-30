{{ 
    config(
        partition_by='date', 
        materialized='incremental',
) }}

select *
from {{ source('BASE_FLIPSIDE', 'ez_token_transfers') }}