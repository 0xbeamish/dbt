{{
    config(
        materialized='table',
        snowflake_warehouse='AERODROME',
        database='aerodrome',
        schema='raw',
        alias='fact_aerodrome_swap_volume_per_pair'
    )
}}

select
    DATE_TRUNC(DAY, block_timestamp) as date,
    pool_address,
    is_stable_pool,
    LEAST(token_in_symbol, token_out_symbol) as token_a,
    GREATEST(token_in_symbol, token_out_symbol) as token_b,
    SUM(amount_in_usd) as volume_usd,
from {{ ref('fact_aerodrome_swaps') }}
group by 1, 2, 3, 4, 5