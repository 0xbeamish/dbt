{{
    config(
        materialized = 'incremental',
        snowflake_warehouse = 'REF_FINANCE',
        unique_key = ['date']
    )
}}

select
    date(block_timestamp) as date,
    count(distinct(concat(tx_hash, swap_index))) as daily_swaps,
    count(distinct(trader)) as unique_traders,
    SUM(CASE
        WHEN amount_out_usd >= amount_in_usd * 10 THEN amount_in_usd
        ELSE amount_out_usd
    END) AS volume
from {{ source('NEAR_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
WHERE platform ilike '%ref-%'
AND coalesce(amount_out_usd, 0) < 1e7 -- No single swaps larger than 10m
AND coalesce(amount_in_usd, 0) < 1e7 -- No single swaps larger than 10m
{% if is_incremental() %}
    AND date(block_timestamp) > (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
group by 1
