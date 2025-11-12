{{
    config(
        materialized='incremental',
        unique_key=['date', 'chain', 'token_pair'],
        snowflake_warehouse='FLUID',
    )
}}

SELECT 
    block_date::date as date
    , blockchain as chain
    , token_pair as token_pair
    , count(*) as spot_txns
    , count(distinct tx_from_hex) as spot_dau
    , sum(amount_usd) as spot_volume 
FROM {{ source('DUNE_DEX_VOLUMES', 'trades') }}
WHERE project = 'fluid'
{% if is_incremental() %}
    AND block_date > (select max(date) from {{ this }})
{% endif %}
GROUP BY 1,2,3
