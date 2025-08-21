{{config(
    materialized = 'table',
    snowflake_warehouse = 'HEAVEN'
)}}



SELECT 
    BLOCK_TIMESTAMP::date AS date, 
    SUM(burn_amount / 1e9) AS light_burned,
    SUM(SUM(burn_amount / 1e9)) OVER (ORDER BY BLOCK_TIMESTAMP::date) AS cumulative_light_burned
FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_burn_actions') }}
WHERE LOWER(mint) = LOWER('LiGHtkg3uTa9836RaNkKLLriqTNRcMdRAhqjGWNv777')
    AND LOWER(burn_authority) = LOWER('34h9xBFX2fTpVXW2XfeFLquJ5pp1mhfPTNqzfAHc8vpF')
GROUP BY date